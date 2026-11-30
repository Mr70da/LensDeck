import AppKit
import CoreMedia
import Metal
import ScreenCaptureKit

/// Live picture of one screen as a Metal texture (ScreenCaptureKit, 60 fps, mouse pointer included).
/// Needs Screen Recording permission (System Settings › Privacy & Security).
final class DisplayCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    let displayID: CGDirectDisplayID
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "DisplayCapture", qos: .userInteractive)
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var latestChanged = false
    private var cache: CVMetalTextureCache?
    private var current: CVMetalTexture?
    /// Pixel size of the last frame (width / height = the panel's shape).
    private(set) var frameSize = CGSize(width: 16, height: 9)
    var onError: ((String) -> Void)?
    /// Every new frame, on the capture queue (for drawing it without Metal).
    var onFrame: ((CVPixelBuffer) -> Void)?

    init(displayID: CGDirectDisplayID) {
        self.displayID = displayID
    }

    /// Permission check without asking. `request()` shows macOS's prompt (once).
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    @discardableResult static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// Starts once the screen shows up in ScreenCaptureKit (a new virtual screen takes a moment).
    /// Capture at most 5K wide / 2880 high (a super-wide HiDPI screen would be 7680 px: more than the
    /// glasses can show, and heavy to copy 60 times a second).
    static func captureSize(_ s: CGSize) -> CGSize {
        let k = min(1, 5120 / max(s.width, 1), 2880 / max(s.height, 1))
        return CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
    }

    func start(size: CGSize, attempt: Int = 0) {
        let size = Self.captureSize(size)
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self else { return }
            guard let display = content?.displays.first(where: { $0.displayID == self.displayID }) else {
                if attempt < 20 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.start(size: size, attempt: attempt + 1) }
                } else {
                    DispatchQueue.main.async {
                        self.onError?(error.map { "Can't capture the screen: \($0.localizedDescription)" }
                                      ?? "Can't find the virtual screen to capture.")
                    }
                }
                return
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.width = Int(size.width)
            cfg.height = Int(size.height)
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.colorSpaceName = CGColorSpace.sRGB
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            cfg.queueDepth = 6
            cfg.showsCursor = true
            cfg.capturesAudio = false
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            do {
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
            } catch {
                DispatchQueue.main.async { self.onError?(error.localizedDescription) }
                return
            }
            self.stream = s
            s.startCapture { err in
                if let err { DispatchQueue.main.async { self.onError?("Screen capture didn't start: \(err.localizedDescription)") } }
            }
        }
    }

    func stop() {
        stream?.stopCapture { _ in }
        stream = nil
    }

    /// The screen's mode changed (another size picked in System Settings): capture at the new size.
    func resize(_ size: CGSize) {
        guard let stream else { return }
        let size = Self.captureSize(size)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(size.width)
        cfg.height = Int(size.height)
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.colorSpaceName = CGColorSpace.sRGB
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.queueDepth = 6
        cfg.showsCursor = true
        stream.updateConfiguration(cfg) { _ in }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pb = sb.imageBuffer else { return }
        lock.lock()
        latest = pb
        latestChanged = true
        frameSize = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        lock.unlock()
        onFrame?(pb)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onError?("Screen capture stopped: \(error.localizedDescription)") }
    }

    /// Newest frame as a texture (sRGB view, so SceneKit shows the colors unchanged). Call per rendered frame.
    func texture(device: MTLDevice) -> MTLTexture? {
        lock.lock(); defer { lock.unlock() }
        if cache == nil { CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) }
        if latestChanged, let pb = latest, let cache {
            latestChanged = false
            var tex: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, .bgra8Unorm_srgb,
                                                      CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &tex)
            if let tex { current = tex }
        }
        return current.flatMap(CVMetalTextureGetTexture)
    }
}
