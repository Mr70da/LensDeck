import AppKit
import AVFoundation
import SceneKit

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
        }
        return current.flatMap(CVMetalTextureGetTexture)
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
        guard let mode else { return }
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

    // Runs on SceneKit's render thread every frame, for each eye view.
    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        if let device = renderer.device, let tex = frames.texture(device: device), tex !== lastTexture {
            lastTexture = tex
            eyeNodes.forEach { $0.geometry?.firstMaterial?.diffuse.contents = tex }
        }
        let head = headTracker?.orientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let yaw = simd_quatf(angle: dragYaw, axis: SIMD3(0, 1, 0))
        let pitch = simd_quatf(angle: dragPitch, axis: SIMD3(1, 0, 0))
        let q = yaw * head * pitch
        if renderer.pointOfView === cameras[0] || renderer.pointOfView === cameras[1] {
            renderer.pointOfView?.simdOrientation = q
        }
    }
}
