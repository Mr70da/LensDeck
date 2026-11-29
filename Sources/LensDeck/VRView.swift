import AppKit
import AVFoundation
import SceneKit
import CoreImage

/// Latest video frame of an AVPlayer as a Metal texture (decoded once, shared by both eyes).
final class VideoTextureSource {
    private let player: AVPlayer
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ])
    private var item: AVPlayerItem?
    private var itemObs: NSKeyValueObservation?
    private var cache: CVMetalTextureCache?
    private var current: CVMetalTexture?   // keeps the texture's memory alive while SceneKit draws it
    private var lastAverage = 0.0
    private let ci = CIContext(options: [.workingColorSpace: NSNull()])
    /// Average color of the picture (updated a few times a second), for the theater's screen glow.
    private(set) var averageColor = SIMD3<Float>(0.3, 0.3, 0.35)
    private let lock = NSLock()
    static var pixelFormat = MTLPixelFormat.bgra8Unorm_srgb

    init(player: AVPlayer) {
        self.player = player
        itemObs = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] p, _ in
            DispatchQueue.main.async { self?.attach(p.currentItem) }
        }
    }

    private func attach(_ newItem: AVPlayerItem?) {
        lock.lock(); defer { lock.unlock() }
        guard newItem !== item else { return }
        item?.remove(output)
        item = newItem
        newItem?.add(output)
        current = nil
    }

    private static func average(_ pb: CVPixelBuffer, _ ctx: CIContext) -> SIMD3<Float>? {
        let img = CIImage(cvPixelBuffer: pb)
        guard let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: img,
                                                                    kCIInputExtentKey: CIVector(cgRect: img.extent)]),
              let out = f.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        ctx.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return SIMD3(Float(px[0]), Float(px[1]), Float(px[2])) / 255
    }

    /// Call once per rendered frame. Returns the newest frame, or the previous one if nothing new arrived.
    func texture(device: MTLDevice) -> MTLTexture? {
        lock.lock(); defer { lock.unlock() }
        if cache == nil { CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) }
        let t = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: t), let cache,
           let pb = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
            var tex: CVMetalTexture?
            // sRGB view: SceneKit samples in linear light and re-encodes on output, so colors come out unchanged.
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, Self.pixelFormat,
                                                      CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &tex)
            if let tex { current = tex }
            let now = CACurrentMediaTime()
            if now - lastAverage > 0.2 {
                lastAverage = now
                averageColor = Self.average(pb, ci) ?? averageColor
            }
        }
        return current.flatMap(CVMetalTextureGetTexture)
    }
}

/// Both eyes of a spatial video (iPhone 15 Pro and later, Apple Vision Pro: MV-HEVC), as two Metal textures.
/// AVFoundation decodes the two views itself; we ask for "video, left and right eye" and get one picture per eye.
@available(macOS 14.2, *)
final class SpatialTextureSource {
    private let player: AVPlayer
    private let output: AVPlayerVideoOutput
    private var cache: CVMetalTextureCache?
    private var current: [CVMetalTexture?] = [nil, nil]
    private let lock = NSLock()

    init(player: AVPlayer) {
        self.player = player
        let spec = AVVideoOutputSpecification(tagCollections: [[CMTag.mediaType(.video), CMTag.stereoView([.leftEye, .rightEye])]])
        spec.defaultPixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                             kCVPixelBufferMetalCompatibilityKey as String: true]
        output = AVPlayerVideoOutput(specification: spec)
    }

    func attach() { player.videoOutput = output }
    func detach() { if player.videoOutput === output { player.videoOutput = nil } }

    /// Newest left and right pictures (or the previous ones if no new frame arrived).
    func textures(device: MTLDevice) -> (MTLTexture?, MTLTexture?) {
        lock.lock(); defer { lock.unlock() }
        if cache == nil { CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) }
        if let cache, let r = output.taggedBuffers(forHostTime: CMClockGetTime(CMClockGetHostTimeClock())) {
            for tb in r.taggedBufferGroup {
                guard case let .pixelBuffer(pb) = tb.buffer else { continue }
                let eye = tb.tags.firstValue(matchingCategory: .stereoView) == .rightEye ? 1 : 0
                var tex: CVMetalTexture?
                CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, VideoTextureSource.pixelFormat,
                                                          CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &tex)
                if let tex { current[eye] = tex }
            }
        }
        return (current[0].flatMap(CVMetalTextureGetTexture), current[1].flatMap(CVMetalTextureGetTexture))
    }

    /// True if the file is a spatial (stereo multiview) video.
    static func isSpatial(_ asset: AVAsset) async -> Bool {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let chars = try? await track.load(.mediaCharacteristics) else { return false }
        return chars.contains(.containsStereoMultiviewVideo)
    }
}

/// A 360/180 video layout the player can show.
struct VRMode: Equatable {
    let name: String
    let projection: VRProjection
    let packing: VRPacking

    static let all: [VRMode] = [
        VRMode(name: "360° (2D)", projection: .equirect360, packing: .mono),
        VRMode(name: "360° 3D Top-Bottom", projection: .equirect360, packing: .topBottom),
        VRMode(name: "180° 3D Side-by-Side", projection: .equirect180, packing: .sideBySide),
        VRMode(name: "YouTube 360° (2D)", projection: .eac, packing: .mono),
        VRMode(name: "YouTube 360° 3D", projection: .eac, packing: .topBottom),
    ]

    /// Spatial video (iPhone / Vision Pro): a floating window in the dark, or in the cinema room.
    static let spatialWindow = VRMode(name: "Spatial video", projection: .window, packing: .stereoTracks)
    static let spatialTheater = VRMode(name: "Spatial video · Theater", projection: .theater, packing: .stereoTracks)

    /// A normal or 3D movie shown in the cinema room.
    static func theater(_ stereo: StereoMode) -> VRMode {
        let packing: VRPacking
        switch stereo {
        case .halfSBS, .fullSBS: packing = .sideBySide
        case .halfTB, .fullTB: packing = .topBottom
        case .flat: packing = .mono
        }
        return VRMode(name: "Theater · \(stereo.rawValue)", projection: .theater, packing: packing)
    }

    /// File-name based guess for local files ("360", "180", "VR180", "TB", "SBS"…).
    static func guess(fileName: String, size: CGSize) -> VRMode? {
        let name = fileName.uppercased()
        let tokens = Set(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        let aspect = size.width / max(size.height, 1)
        if tokens.contains("EAC") { return aspect < 1.2 ? all[4] : all[3] }
        if tokens.contains("VR180") || tokens.contains("180") { return all[2] }
        if tokens.contains("360") || tokens.contains("VR360") || tokens.contains("VR") {
            return aspect < 1.5 ? all[1] : all[0]   // 1:1 = two 2:1 panoramas stacked
        }
        return nil
    }
}

/// Shows 360/180 video around you: one SceneKit camera per eye at the center of the video sphere,
/// turned by the glasses' head tracking (plus mouse drag). Sits under StereoView, which keeps the HUD on top.
final class VRView: NSView, SCNSceneRendererDelegate {
    let player: AVPlayer
    var headTracker: HeadTracker?

    var mode: VRMode? { didSet { if mode != oldValue { rebuild() } } }
    var swapEyes = false { didSet { applyEyes() } }
    /// Horizontal field of view per eye in degrees. The Air 4 Pro shows ~40° per eye, so 40 is "true size".
    var fieldOfView: CGFloat = 50 { didSet { cameras.forEach { $0.camera?.fieldOfView = fieldOfView } } }
    /// Extra turn from mouse drag, in radians.
    var dragYaw: Float = 0
    var dragPitch: Float = 0
    /// Width / height of one eye's picture, for the theater screen.
    var screenAspect: CGFloat = 16.0 / 9.0 { didSet { if mode?.projection == .theater, abs(screenAspect - oldValue) > 0.01 { rebuild() } } }
    private var room: SCNNode?
    private var spatialSource: AnyObject?      // SpatialTextureSource on macOS 14.2+
    private var spatialLast: [MTLTexture?] = [nil, nil]
    private let screenLight = SCNNode()

    private let scene = SCNScene()
    private lazy var frames = VideoTextureSource(player: player)
    private var lastTexture: MTLTexture?
    private let views = [SCNView(), SCNView()]
    private let cameras = [SCNNode(), SCNNode()]
    private var eyeNodes: [SCNNode] = []

    init(player: AVPlayer) {
        self.player = player
        super.init(frame: .zero)
        _ = frames
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        scene.background.contents = NSColor.black

        for i in 0..<2 {
            let cam = SCNCamera()
            cam.projectionDirection = .horizontal
            cam.fieldOfView = fieldOfView
            cam.zNear = 0.1
            cam.zFar = 200
            cam.categoryBitMask = 1 << i
            cameras[i].camera = cam
            scene.rootNode.addChildNode(cameras[i])

            let v = views[i]
            v.scene = scene
            v.pointOfView = cameras[i]
            v.backgroundColor = .black
            v.rendersContinuously = true
            v.isPlaying = true
            v.antialiasingMode = .none
            v.delegate = self
            addSubview(v)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    /// Let clicks and drags fall through to StereoView above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var isStereoScreen: Bool { bounds.width / max(bounds.height, 1) >= 3.0 }

    override func layout() {
        super.layout()
        let n = isStereoScreen ? 2 : 1
        let w = bounds.width / CGFloat(n)
        for i in 0..<2 {
            views[i].isHidden = i >= n
            views[i].frame = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height)
        }
    }

    private func rebuild() {
        eyeNodes.forEach { $0.removeFromParentNode() }
        eyeNodes = []
        room?.removeFromParentNode()
        room = nil
        updateSpatialSource()
        guard let mode else { return }
        if mode.projection == .theater || mode.projection == .window { buildTheater(mode); applyEyes(); return }
        for eye in 0..<2 {
            let geo = VRGeometry.make(mode.projection, packing: mode.packing, eye: eye)
            geo.firstMaterial?.diffuse.contents = lastTexture ?? NSColor.black
            let node = SCNNode(geometry: geo)
            scene.rootNode.addChildNode(node)
            eyeNodes.append(node)
        }
        applyEyes()
    }

    private func applyEyes() {
        for (eye, node) in eyeNodes.enumerated() {
            // Left screen half uses camera 0 (mask 1). Swapping gives each camera the other eye's sphere.
            let shownOn = swapEyes ? 1 - eye : eye
            node.categoryBitMask = 1 << shownOn
        }
    }

    func resetDrag() { dragYaw = 0; dragPitch = 0 }

    /// What each eye shows right now (screenshots for the README and visual tests).
    func eyeSnapshots() -> [NSImage] { views.filter { !$0.isHidden }.map { $0.snapshot() } }

    private func updateSpatialSource() {
        spatialLast = [nil, nil]
        guard #available(macOS 14.2, *) else { return }
        if mode?.packing == .stereoTracks {
            let src = (spatialSource as? SpatialTextureSource) ?? SpatialTextureSource(player: player)
            spatialSource = src
            src.attach()
        } else {
            (spatialSource as? SpatialTextureSource)?.detach()
        }
    }

    // MARK: Theater

    /// A cinema room: you sit in the middle, the screen is 7 m ahead (about 31° wide, so the room stays in
    /// view around it), with rows of seats in front of you and walls lit by the picture.
    private func buildTheater(_ mode: VRMode) {
        let r = SCNNode()
        let window = mode.projection == .window
        // The floating window is closer and a little bigger in view (about 38°), like a large TV across the room.
        let screenDist: CGFloat = window ? 4 : 7, screenW: CGFloat = window ? 2.75 : 3.9
        let screenH = screenW / max(screenAspect, 0.5)
        let eyeY: CGFloat = 0, floorY: CGFloat = -1.7, ceilY: CGFloat = 3.6
        let screenY: CGFloat = 0.15            // a little above eye level, like a good seat in the middle
        let roomW: CGFloat = 12, back: CGFloat = 5

        func lambert(_ c: NSColor) -> SCNMaterial {
            let m = SCNMaterial(); m.lightingModel = .lambert; m.diffuse.contents = c; m.isDoubleSided = true; return m
        }
        func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ m: SCNMaterial, chamfer: CGFloat = 0) {
            let b = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
            b.materials = [m]
            let n = SCNNode(geometry: b)
            n.position = SCNVector3(x, y, z)
            r.addChildNode(n)
        }
        if window {
            // Just the picture, floating in the dark with a soft frame.
            let glow = SCNPlane(width: screenW + 0.08, height: screenH + 0.08)
            glow.cornerRadius = 0.06
            let gm = SCNMaterial(); gm.lightingModel = .constant; gm.diffuse.contents = NSColor(white: 1, alpha: 0.08)
            glow.materials = [gm]
            let gn = SCNNode(geometry: glow)
            gn.position = SCNVector3(0, 0, -screenDist - 0.01)
            r.addChildNode(gn)
        }
        let wall = lambert(NSColor(white: 0.2, alpha: 1))
        let floor = lambert(NSColor(calibratedRed: 0.2, green: 0.1, blue: 0.1, alpha: 1))
        let seat = lambert(NSColor(calibratedRed: 0.32, green: 0.05, blue: 0.07, alpha: 1))
        let depth = screenDist + back + 0.5
        let midZ = -(screenDist + 0.5) + depth / 2
        if !window {
        box(roomW, 0.05, depth, 0, floorY, midZ, floor)                                   // floor
        box(roomW, 0.05, depth, 0, ceilY, midZ, wall)                                     // ceiling
        box(0.05, ceilY - floorY, depth, -roomW / 2, (ceilY + floorY) / 2, midZ, wall)    // left
        box(0.05, ceilY - floorY, depth, roomW / 2, (ceilY + floorY) / 2, midZ, wall)     // right
        box(roomW, ceilY - floorY, 0.05, 0, (ceilY + floorY) / 2, -(screenDist + 0.5), wall)  // front
        box(roomW, ceilY - floorY, 0.05, 0, (ceilY + floorY) / 2, back, wall)             // back
        // Rows of seats in front of you, lower than your eyes so they frame the screen.
        // Seat backs: their tops just show at the bottom of your view, like sitting a few rows back.
        for row in 1...3 {
            let z = -CGFloat(row) * 1.25
            let top = -0.18 - CGFloat(row) * 0.12
            let h = top - floorY
            for k in -4...4 {
                box(0.52, h, 0.12, CGFloat(k) * 0.62 + (row % 2 == 0 ? 0.31 : 0), floorY + h / 2, z, seat, chamfer: 0.05)
            }
        }
        // Black border around the screen.
        box(screenW + 0.25, screenH + 0.25, 0.04, 0, screenY + eyeY, -screenDist - 0.06, lambert(.black))
        }
        let centerY = window ? 0 : screenY + eyeY
        room = r
        scene.rootNode.addChildNode(r)
        defer { r.enumerateHierarchy { n, _ in n.categoryBitMask = 0b11 } }   // the room is seen by both eye cameras

        // The screen itself: one quad per eye, unlit, showing that eye's half of the frame.
        for eye in 0..<2 {
            let region: (CGFloat, CGFloat, CGFloat, CGFloat)
            switch mode.packing {
            case .mono, .stereoTracks: region = (0, 0, 1, 1)
            case .topBottom: region = (0, eye == 0 ? 0 : 0.5, 1, 0.5)
            case .sideBySide: region = (eye == 0 ? 0 : 0.5, 0, 0.5, 1)
            }
            let p = SCNPlane(width: screenW, height: screenH)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = lastTexture ?? NSColor.black
            m.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(region.2, region.3, 1),
                                                         SCNMatrix4MakeTranslation(region.0, region.1, 0))
            p.materials = [m]
            let n = SCNNode(geometry: p)
            n.position = SCNVector3(0, centerY, -screenDist)
            scene.rootNode.addChildNode(n)
            eyeNodes.append(n)
        }
        guard !window else { return }
        // Light from the screen (its color follows the picture) and a faint room light.
        let l = SCNLight()
        l.type = .omni
        l.intensity = 700
        l.attenuationStartDistance = 2
        l.attenuationEndDistance = 16
        screenLight.light = l
        screenLight.position = SCNVector3(0, screenY, -screenDist + 1.2)
        r.addChildNode(screenLight)
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light!.type = .ambient
        amb.light!.intensity = 140
        amb.light!.color = NSColor(white: 0.6, alpha: 1)
        r.addChildNode(amb)
    }

    // Runs on SceneKit's render thread every frame, for each eye view.
    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let spatial = mode?.packing == .stereoTracks
        if let device = renderer.device, let tex = frames.texture(device: device), tex !== lastTexture {
            lastTexture = tex
            if !spatial { eyeNodes.forEach { $0.geometry?.firstMaterial?.diffuse.contents = tex } }
        }
        // Spatial video: each eye's screen gets its own picture.
        if spatial, #available(macOS 14.2, *), let device = renderer.device, let src = spatialSource as? SpatialTextureSource {
            let (l, r) = src.textures(device: device)
            for (i, t) in [l, r].enumerated() where t != nil && t !== spatialLast[i] && eyeNodes.indices.contains(i) {
                spatialLast[i] = t
                eyeNodes[i].geometry?.firstMaterial?.diffuse.contents = t
            }
        }
        let head = headTracker?.orientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let yaw = simd_quatf(angle: dragYaw, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatf(angle: dragPitch, axis: SIMD3(1, 0, 0))
        let q = yaw * head * pitch
        if renderer.pointOfView === cameras[0] || renderer.pointOfView === cameras[1] {
            renderer.pointOfView?.simdOrientation = q
        }
        // In the cinema room the eyes are 64 mm apart (real depth); inside a 360° sphere they share the center.
        let theater = mode?.projection == .theater || mode?.projection == .window
        for (i, c) in cameras.enumerated() {
            let x: Float = theater ? (i == 0 ? -0.032 : 0.032) * (swapEyes ? -1 : 1) : 0
            c.simdPosition = q.act(SIMD3(x, 0, 0))
        }
        if mode?.projection == .theater, let light = screenLight.light {
            let c = frames.averageColor
            let lum = max(0.05, 0.3 * c.x + 0.6 * c.y + 0.1 * c.z)
            light.color = NSColor(calibratedRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
            light.intensity = CGFloat(500 + 1800 * lum)
        }
    }
}
