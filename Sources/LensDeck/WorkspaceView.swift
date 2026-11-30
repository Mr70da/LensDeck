import AppKit
import SceneKit
import simd

/// Which head movements turn the view. With "left/right only" the screens stay at eye level whatever
/// you do with your chin, and with "fixed" they behave like the glasses' normal screen.
enum HeadFollow: Int, CaseIterable {
    case both, horizontal, vertical, off

    var title: String {
        switch self {
        case .both: return "Look around"
        case .horizontal: return "Left/right only"
        case .vertical: return "Up/down only"
        case .off: return "Fixed screens"
        }
    }
    var symbol: String {
        switch self {
        case .both: return "arrow.up.and.down.and.arrow.left.and.right"
        case .horizontal: return "arrow.left.and.right"
        case .vertical: return "arrow.up.and.down"
        case .off: return "lock"
        }
    }
}

/// The 3D workspace: each virtual screen is a big flat panel floating around you (first in front,
/// second on the right, third on the left), drawn once per eye so it has real depth on the glasses.
/// The panels stay put in the room while you turn your head (unless pinned, or head tracking is limited).
final class WorkspaceView: NSView, SCNSceneRendererDelegate {
    final class Panel {
        let capture: PanelSource
        /// Not one of the Mac's screens (a Windows PC's stream): kept after them, and the mouse never jumps there.
        var extra = false
        let node = SCNNode()
        let frame = SCNNode()
        let plane = SCNPlane(width: 1.6, height: 0.9)
        let framePlane = SCNPlane(width: 1.64, height: 0.94)
        var pinned = false
        var aspect: CGFloat = 16.0 / 9.0
        var lastTexture: MTLTexture?

        init(capture: PanelSource) {
            self.capture = capture
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = NSColor(white: 0.08, alpha: 1)
            m.diffuse.minificationFilter = .linear
            m.diffuse.magnificationFilter = .linear
            m.isDoubleSided = false
            plane.materials = [m]
            plane.cornerRadius = 0
            let fm = SCNMaterial()
            fm.lightingModel = .constant
            fm.diffuse.contents = NSColor(white: 1, alpha: 0.10)
            framePlane.materials = [fm]
            framePlane.cornerRadius = 0.03
            node.geometry = plane
            frame.geometry = framePlane
            frame.position = SCNVector3(0, 0, -0.01)
            frame.renderingOrder = -1
            node.addChildNode(frame)
        }
    }

    var headTracker: HeadTracker?
    /// Gaze target changed (index into `panels`), for "mouse follows your eyes".
    var onGazeChange: ((Int?) -> Void)?

    private(set) var panels: [Panel] = []
    private let panelLock = NSLock()

    /// How far the screens are, in meters (1.5…10). The glasses' own picture sits ~4 m away.
    var distance: Float = {
        let v = UserDefaults.standard.float(forKey: "workspaceDistance")
        return v == 0 ? 5 : v
    }() {
        didSet {
            distance = min(max(distance, 1.5), 10)
            UserDefaults.standard.set(distance, forKey: "workspaceDistance")
            layoutPanels(animated: true)
        }
    }
    var follow: HeadFollow = HeadFollow(rawValue: UserDefaults.standard.integer(forKey: "workspaceFollow")) ?? .both {
        didSet { UserDefaults.standard.set(follow.rawValue, forKey: "workspaceFollow") }
    }
    /// Screen size multiplier (0.4…2.5). At 1 a 16:9 screen is 3 m wide: a 135" screen, which at 5 m
    /// fills most of the glasses' view. Wider screens (ultrawide) keep the height and get wider.
    var panelScale: CGFloat = {
        let v = UserDefaults.standard.double(forKey: "workspaceScale")
        return v == 0 ? 1 : CGFloat(v)
    }() {
        didSet {
            panelScale = min(max(panelScale, 0.4), 2.5)
            UserDefaults.standard.set(Double(panelScale), forKey: "workspaceScale")
            layoutPanels(animated: true)
        }
    }
    /// Head speed: 1 = the screens stay put in the room; 2 = turning your head 20° moves the view 40°
    /// (switch screens with small head turns); 0.5 = slow and calm.
    var headSpeed: Float = {
        let v = UserDefaults.standard.float(forKey: "workspaceHeadSpeed")
        return v == 0 ? 1 : v
    }() {
        didSet {
            headSpeed = min(max((headSpeed * 10).rounded() / 10, 0.3), 3)
            UserDefaults.standard.set(headSpeed, forKey: "workspaceHeadSpeed")
        }
    }
    /// How hard tiny head movements are filtered out (higher = calmer screens, a bit more lag).
    enum Steadiness: Int, CaseIterable { case low, medium, high
        var title: String { ["Responsive", "Steady", "Very steady"][rawValue] }
        /// One-euro filter: cutoff (Hz) when still, and how fast it opens up with head speed.
        var minCutoff: Float { [1.2, 0.5, 0.2][rawValue] }
        var beta: Float { [6, 4, 2.5][rawValue] }
        /// Movements smaller than this (degrees) are ignored while you hold still.
        var deadZone: Float { [0.04, 0.10, 0.20][rawValue] }
    }
    /// Stop turning at the outer screens' edges, so you never look past them into empty black.
    var stopAtEdges: Bool = UserDefaults.standard.object(forKey: "workspaceStopAtEdges") as? Bool ?? true {
        didSet { UserDefaults.standard.set(stopAtEdges, forKey: "workspaceStopAtEdges") }
    }
    /// How far the view may turn (radians, yaw: + = left), so its side edge stops at the last screen's edge.
    private var yawLimits: ClosedRange<Float>?
    /// Screens bend around you (a cylinder centered on your head) instead of being flat.
    var curved: Bool = Settings.curved { didSet { if curved != oldValue { layoutPanels(animated: false) } } }
    /// Extra turn of the whole arc of screens (radians, + = screens move right→left), set by switchScreen.
    private var worldYaw: Float = 0

    var steadiness: Steadiness = Steadiness(rawValue: UserDefaults.standard.object(forKey: "workspaceSteady") as? Int ?? 1) ?? .medium {
        didSet { UserDefaults.standard.set(steadiness.rawValue, forKey: "workspaceSteady") }
    }

    /// Size in meters of a panel with this shape.
    private func panelSize(aspect: CGFloat) -> CGSize {
        let baseHeight = 3.0 / (16.0 / 9.0) * panelScale     // 1.69 m
        if aspect >= 1 { return CGSize(width: baseHeight * aspect, height: baseHeight) }
        let h = 3.0 * panelScale * 0.8                          // portrait: tall, not tiny
        return CGSize(width: h * aspect, height: h)
    }

    private let scene = SCNScene()
    private let world = SCNNode()
    private let head = SCNNode()
    private let cameras = [SCNNode(), SCNNode()]
    private let views = [SCNView(), SCNView()]
    private let ipd: Float = 0.064
    // Filtered head angles (radians): tiny sensor jitter and hand tremor would make text shimmer.
    private var yawFilter = OneEuro(), pitchFilter = OneEuro()
    private var yaw: Float = 0, pitch: Float = 0
    private var gazed: Int?
    private let labels = [NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]
    private var labelHide: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        scene.background.contents = NSColor.black
        scene.rootNode.addChildNode(world)
        scene.rootNode.addChildNode(head)
        for i in 0..<2 {
            let cam = SCNCamera()
            cam.projectionDirection = .horizontal
            cam.fieldOfView = 40          // the Air 4 Pro shows ~40° across per eye: true size
            cam.zNear = 0.05
            cam.zFar = 100
            cameras[i].camera = cam
            cameras[i].position = SCNVector3(CGFloat(i == 0 ? -ipd / 2 : ipd / 2), 0, 0)
            head.addChildNode(cameras[i])
            let v = views[i]
            v.scene = scene
            v.pointOfView = cameras[i]
            v.backgroundColor = .black
            v.rendersContinuously = true
            v.isPlaying = true
            v.antialiasingMode = .multisampling4X   // smooth panel edges
            v.delegate = self
            addSubview(v)
        }
        for l in labels {
            l.font = .systemFont(ofSize: 24, weight: .semibold)
            l.textColor = .white
            l.alignment = .center
            l.wantsLayer = true
            l.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.75).cgColor
            l.layer?.cornerRadius = 10
            l.isHidden = true
            addSubview(l)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private var isStereoScreen: Bool { bounds.width / max(bounds.height, 1) >= 3.0 }

    override func layout() {
        super.layout()
        let n = isStereoScreen ? 2 : 1
        let w = bounds.width / CGFloat(n)
        for i in 0..<2 {
            views[i].isHidden = i >= n
            views[i].frame = CGRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height)
        }
        // A single (2D) view looks from between the eyes.
        cameras[0].position = SCNVector3(n == 1 ? 0 : CGFloat(-ipd / 2), 0, 0)
    }

    /// A message in both eyes at the same spot (so it appears at screen depth).
    func flash(_ text: String, duration: TimeInterval = 1.6) {
        let n = isStereoScreen ? 2 : 1
        let w = bounds.width / CGFloat(n)
        for (i, l) in labels.enumerated() {
            l.stringValue = "  \(text)  "
            l.sizeToFit()
            l.frame = NSRect(x: CGFloat(i) * w + (w - l.frame.width) / 2, y: 70, width: l.frame.width, height: l.frame.height + 10)
            l.isHidden = i >= n
        }
        labelHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.labels.forEach { $0.isHidden = true } }
        labelHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    // MARK: Panels

    /// A screen to show. The Mac's screens come first (in order); extra ones (a Windows PC) after them.
    func add(_ capture: PanelSource, extra: Bool = false, at index: Int? = nil) {
        let p = Panel(capture: capture)
        p.extra = extra
        world.addChildNode(p.node)
        panelLock.lock()
        let macCount = panels.firstIndex { $0.extra } ?? panels.count
        if extra { panels.append(p) } else { panels.insert(p, at: min(index ?? macCount, macCount)) }
        panelLock.unlock()
        layoutPanels(animated: false)
    }

    func remove(_ capture: PanelSource) {
        panelLock.lock()
        let gone = panels.filter { $0.capture === capture }
        panels.removeAll { $0.capture === capture }
        panelLock.unlock()
        gone.forEach { $0.node.removeFromParentNode() }
        layoutPanels(animated: true)
    }

    func removeAll() {
        panelLock.lock(); let all = panels; panels = []; panelLock.unlock()
        all.forEach { $0.node.removeFromParentNode() }
    }

    /// Half the angle a screen of this width covers seen from your head.
    private func halfAngle(width: CGFloat) -> Float {
        curved ? Float(width) / 2 / distance : atan(Float(width) / 2 / distance)
    }

    /// Angle (radians, + = right) of each arc slot: 0 center, 1 right, 2 left, edge to edge with a small gap.
    private func slotAngle(_ i: Int) -> Float {
        func half(_ j: Int) -> Float {
            guard panels.indices.contains(j) else { return 0 }
            return halfAngle(width: panelSize(aspect: panels[j].aspect).width)
        }
        let gap: Float = 2.5 * .pi / 180
        // 0 in front; then right, left, right, left… each next to the one before it on that side.
        if i <= 0 { return 0 }
        let prev = i <= 2 ? 0 : i - 2
        let d = half(prev) + gap + half(i)
        return i % 2 == 1 ? slotAngle(prev) + d : slotAngle(prev) - d
    }

    /// Puts every panel in its place on a circle around you, facing you. Pinned panels stay in front of your eyes.
    func layoutPanels(animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.25 : 0
        for (i, p) in panels.enumerated() {
            let size = panelSize(aspect: p.aspect)
            p.plane.width = size.width
            p.plane.height = size.height
            p.framePlane.width = size.width + 0.06
            p.framePlane.height = size.height + 0.06
            if curved {
                // A slice of a cylinder around your head: every point of the screen is equally far away.
                p.node.geometry = Self.curvedPanel(width: size.width, height: size.height, radius: CGFloat(distance),
                                                   material: p.plane.firstMaterial!)
                p.frame.geometry = Self.curvedPanel(width: size.width + 0.06, height: size.height + 0.06,
                                                    radius: CGFloat(distance) + 0.01, material: p.framePlane.firstMaterial!)
            } else {
                p.node.geometry = p.plane
                p.frame.geometry = p.framePlane
            }
            if p.pinned {
                p.node.simdTransform = Self.placement(angle: 0, distance: distance)
            } else {
                p.node.simdTransform = Self.placement(angle: slotAngle(i), distance: distance)
            }
        }
        SCNTransaction.commit()
        updateFrames()
        updateYawLimits()
    }

    private func updateYawLimits() {
        let halfView: Float = 20 * .pi / 180        // half of the 40° per-eye view
        var left = Float.infinity, right = -Float.infinity   // screen edges, + = right
        for (i, p) in panels.enumerated() where !p.pinned {
            let half = halfAngle(width: panelSize(aspect: p.aspect).width)
            left = min(left, slotAngle(i) - half)
            right = max(right, slotAngle(i) + half)
        }
        guard left.isFinite else { yawLimits = nil; return }
        // Looking at angle a means yaw = -a. If the screens are narrower than the view, don't turn at all.
        let lookRight = max(right - halfView, 0), lookLeft = min(left + halfView, 0)
        yawLimits = (-lookRight)...(-lookLeft)
    }

    /// Soft stop: the view slows over the last couple of degrees instead of hitting a wall.
    private static func softClamp(_ x: Float, _ r: ClosedRange<Float>) -> Float {
        let soft: Float = 2.5 * .pi / 180
        if x > r.upperBound - soft { return r.upperBound - soft + soft * tanh((x - (r.upperBound - soft)) / soft) }
        if x < r.lowerBound + soft { return r.lowerBound + soft - soft * tanh(((r.lowerBound + soft) - x) / soft) }
        return x
    }

    /// A cylinder slice facing +z, its middle at the origin and its sides bending toward the viewer
    /// (who is `radius` in front of it).
    static func curvedPanel(width: CGFloat, height: CGFloat, radius: CGFloat, material: SCNMaterial) -> SCNGeometry {
        let cols = 48, half = Double(width / 2 / radius)
        var pos: [SCNVector3] = [], uv: [CGPoint] = [], idx: [Int32] = []
        for c in 0...cols {
            let t = Double(c) / Double(cols), a = -half + 2 * half * t
            let x = CGFloat(sin(a)) * radius, z = radius - CGFloat(cos(a)) * radius
            pos.append(SCNVector3(x, height / 2, z)); uv.append(CGPoint(x: t, y: 0))
            pos.append(SCNVector3(x, -height / 2, z)); uv.append(CGPoint(x: t, y: 1))
        }
        for c in 0..<cols {
            let a = Int32(c * 2), b = a + 1, d = a + 2, e = a + 3
            idx += [a, b, d, d, b, e]
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(textureCoordinates: uv)],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        g.materials = [material]
        return g
    }

    /// Double head-turn: swing the arc so the next screen on that side is in front of you.
    /// Returns a message for the user.
    @discardableResult func switchScreen(toRight: Bool) -> String {
        let order = panels.indices.filter { !panels[$0].pinned }.sorted { slotAngle($0) < slotAngle($1) }   // left → right
        guard order.count > 1 else { return "Only one screen" }
        let current = order.min { abs(slotAngle($0) - worldYaw) < abs(slotAngle($1) - worldYaw) }!
        guard let pos = order.firstIndex(of: current) else { return "" }
        let nextPos = pos + (toRight ? 1 : -1)
        guard order.indices.contains(nextPos) else { return toRight ? "No screen further right" : "No screen further left" }
        let target = order[nextPos]
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        worldYaw = slotAngle(target)
        world.simdOrientation = simd_quatf(angle: worldYaw, axis: SIMD3(0, 1, 0))
        SCNTransaction.commit()
        return "Screen \(target + 1) in front"
    }

    private static func placement(angle: Float, distance: Float) -> simd_float4x4 {
        // Turn right by `angle` (rotation about y is counter-clockwise, so negate), then step forward.
        let r = simd_float4x4(simd_quatf(angle: -angle, axis: SIMD3(0, 1, 0)))
        var t = matrix_identity_float4x4
        t.columns.3 = SIMD4(0, 0, -distance, 1)
        return r * t
    }

    func reloadSettings() {
        if distance != Settings.distance { distance = Settings.distance }
        if panelScale != CGFloat(Settings.screenSize) { panelScale = CGFloat(Settings.screenSize) }
        headSpeed = Settings.headSpeed
        steadiness = Steadiness(rawValue: Settings.steadiness) ?? .medium
        stopAtEdges = Settings.stopAtEdges
        follow = HeadFollow(rawValue: Settings.follow) ?? .both
        curved = Settings.curved
    }

    /// Pins (or unpins) the panel you're looking at: a pinned panel stays in front of your eyes
    /// wherever you turn, like the glasses' normal screen. Returns a message for the user.
    @discardableResult func togglePinGazed() -> String {
        guard let i = gazed ?? (panels.isEmpty ? nil : 0) else { return "No screen" }
        let p = panels[i]
        p.pinned.toggle()
        p.node.removeFromParentNode()
        (p.pinned ? head : world).addChildNode(p.node)
        layoutPanels(animated: true)
        return p.pinned ? "Screen \(i + 1) pinned — it follows your head" : "Screen \(i + 1) back in its place"
    }

    var anyPinned: Bool { panels.contains { $0.pinned } }

    /// Makes the way you look now "straight ahead" (left/right and up/down).
    func recenter() {
        headTracker?.recenter()
        yawFilter.reset(); pitchFilter.reset()
        yaw = 0
        pitch = 0
    }

    private func updateFrames() {
        for (i, p) in panels.enumerated() {
            let color: NSColor = p.pinned ? NSColor.systemOrange.withAlphaComponent(0.55)
                : i == gazed && panels.count > 1 ? NSColor.systemBlue.withAlphaComponent(0.45)
                : NSColor(white: 1, alpha: 0.08)
            p.framePlane.firstMaterial?.diffuse.contents = color
        }
    }

    // MARK: Rendering (SceneKit's render thread, once per eye per frame)

    private var lastUpdate: TimeInterval = 0

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        panelLock.lock(); let ps = panels; panelLock.unlock()
        if let device = renderer.device {
            for p in ps {
                if let tex = p.capture.texture(device: device), tex !== p.lastTexture {
                    p.lastTexture = tex
                    p.plane.firstMaterial?.diffuse.contents = tex
                    let a = CGFloat(tex.width) / CGFloat(max(tex.height, 1))
                    if abs(a - p.aspect) > 0.01 {
                        p.aspect = a
                        DispatchQueue.main.async { [weak self] in self?.layoutPanels(animated: false) }
                    }
                }
            }
        }
        // Both eye views call this; move the head once per frame.
        guard time - lastUpdate > 0.004 else { return }
        let dt = Float(min(max(time - lastUpdate, 0.001), 0.1))
        lastUpdate = time

        let q = headTracker?.orientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        // Yaw = the head's turn about the vertical axis alone (swing-twist split). Unlike reading it off
        // the gaze direction, it doesn't jump when you tilt or nod, so "left/right only" stays calm.
        let rawYaw = 2 * atan2(q.imag.y, q.real)
        let noYaw = simd_quatf(angle: -rawYaw, axis: SIMD3(0, 1, 0)) * q
        let rawPitch = asin(max(-1, min(1, noYaw.act(SIMD3<Float>(0, 0, -1)).y)))
        let st = steadiness
        let fy = yawFilter.filter(rawYaw, dt: dt, minCutoff: st.minCutoff, beta: st.beta, deadZone: st.deadZone * .pi / 180)
        let fp = pitchFilter.filter(rawPitch, dt: dt, minCutoff: st.minCutoff, beta: st.beta, deadZone: st.deadZone * .pi / 180)
        yaw = follow == .both || follow == .horizontal ? fy * headSpeed : 0
        // The arc may have been swung by a double head-turn: its edges move with it.
        let limits = yawLimits.map { ($0.lowerBound + worldYaw)...($0.upperBound + worldYaw) }
        if stopAtEdges, let lim = limits, lim.upperBound - lim.lowerBound > 0.09 { yaw = Self.softClamp(yaw, lim) }
        else if stopAtEdges, let lim = limits { yaw = min(max(yaw, lim.lowerBound), lim.upperBound) }
        pitch = follow == .both || follow == .vertical ? fp * headSpeed : 0
        head.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: pitch, axis: SIMD3(1, 0, 0))

        // Which panel is nearest the middle of your view.
        let look = head.simdOrientation.act(SIMD3<Float>(0, 0, -1))
        var best: Int?, bestAngle: Float = .pi
        for (i, p) in ps.enumerated() {
            let pos = simd_normalize(p.node.simdWorldPosition - head.simdWorldPosition)
            let a = acos(max(-1, min(1, simd_dot(pos, look))))
            if a < bestAngle { bestAngle = a; best = i }
        }
        if best != gazed {
            gazed = best
            DispatchQueue.main.async { [weak self] in
                self?.updateFrames()
                self?.onGazeChange?(best)
            }
        }
    }

    var gazedIndex: Int? { gazed }

    /// What each eye shows right now (screenshots for the README and visual tests).
    func eyeSnapshots() -> [NSImage] { views.filter { !$0.isHidden }.map { $0.snapshot() } }
}

/// One-euro filter (Casiez et al.): heavy smoothing while the head is still (no shimmer), almost none
/// while it turns (no lag), plus a small dead zone that holds the picture perfectly still at rest.
struct OneEuro {
    private var x: Float?, dx: Float = 0, out: Float = 0

    mutating func reset() { x = nil; dx = 0; out = 0 }

    mutating func filter(_ value: Float, dt: Float, minCutoff: Float, beta: Float, deadZone: Float) -> Float {
        guard let prev = x else { x = value; out = value; return value }
        var v = value
        // Keep angles continuous across ±180°.
        while v - prev > .pi { v -= 2 * .pi }
        while v - prev < -.pi { v += 2 * .pi }
        func alpha(_ cutoff: Float) -> Float { let tau = 1 / (2 * .pi * cutoff); return 1 / (1 + tau / dt) }
        dx += ((v - prev) / dt - dx) * alpha(1.0)
        let cutoff = minCutoff + beta * abs(dx)
        let smoothed = prev + (v - prev) * alpha(cutoff)
        x = smoothed
        // Dead zone: follow only the part of the movement beyond it.
        let d = smoothed - out
        if abs(d) > deadZone { out += d - (d > 0 ? deadZone : -deadZone) }
        // Once properly turning, catch up fully so the screens end exactly where you look.
        if abs(dx) > 0.35 { out = smoothed }
        return out
    }
}
