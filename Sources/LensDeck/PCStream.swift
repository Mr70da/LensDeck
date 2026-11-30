import AppKit
import CoreMedia
import Metal
import VideoToolbox

/// Anything a Virtual Desktop screen can show: a Mac screen (DisplayCapture) or a Windows PC's stream (PCStream).
protocol PanelSource: AnyObject {
    /// Newest picture as a texture (called once per rendered frame on SceneKit's render thread).
    func texture(device: MTLDevice) -> MTLTexture?
}

extension DisplayCapture: PanelSource {}

/// A Windows PC's screen, sent by the browser on the PC (LensDeck's /pc page) as H.264 over the phone
/// controller's WebSocket, decoded here with the Mac's hardware decoder. Each message is one encoded frame:
/// a flag byte (1 = key frame) followed by Annex B NAL units (key frames carry their SPS and PPS).
final class PCStream: PanelSource {
    /// Ask the PC for a key frame (the decoder lost track, or just started). Called on any queue.
    var requestKeyFrame: (() -> Void)?
    /// Called on the main queue for each new picture size.
    var onSize: ((CGSize) -> Void)?

    private let queue = DispatchQueue(label: "PCStream", qos: .userInteractive)
    private var session: VTDecompressionSession?
    private var format: CMVideoFormatDescription?
    private var sps = Data(), pps = Data()
    private var waitingForKey = true
    private var lastKeyRequest = Date.distantPast

    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var latestChanged = false
    private var cache: CVMetalTextureCache?
    private var current: CVMetalTexture?
    private(set) var frameSize = CGSize.zero
    /// Pictures decoded so far (the window shows frames per second from it).
    private(set) var decoded = 0

    /// One encoded frame from the PC (on the network queue; decoding happens on this stream's own queue).
    func receive(_ message: Data) {
        queue.async { self.decode(message) }
    }

    /// The PC disconnected (or a new one connected): start over at the next key frame.
    func reset() {
        queue.async {
            if let s = self.session { VTDecompressionSessionInvalidate(s) }
            self.session = nil
            self.format = nil
            self.sps = Data(); self.pps = Data()
            self.waitingForKey = true
            self.lock.lock(); self.latest = nil; self.latestChanged = false; self.current = nil; self.lock.unlock()
        }
    }

    /// Newest picture as a CVPixelBuffer (for the preview in the Windows PC window).
    var latestPixelBuffer: CVPixelBuffer? { lock.lock(); defer { lock.unlock() }; return latest }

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

    // MARK: Decoding

    private func askForKeyFrame() {
        waitingForKey = true
        guard Date().timeIntervalSince(lastKeyRequest) > 0.5 else { return }
        lastKeyRequest = Date()
        requestKeyFrame?()
    }

    private func decode(_ message: Data) {
        guard message.count > 1 else { return }
        let isKey = message.first == 1
        var newSPS: Data?, newPPS: Data?, slices: [Data] = []
        for nal in Self.nalUnits(message.dropFirst()) {
            switch nal.first.map({ $0 & 0x1F }) {
            case 7: newSPS = nal
            case 8: newPPS = nal
            case 1, 5: slices.append(nal)
            default: break   // SEI, access unit delimiters…
            }
        }
        if let s = newSPS, let p = newPPS, s != sps || p != pps || session == nil {
            sps = s; pps = p
            makeSession()
        }
        if waitingForKey {
            guard isKey, session != nil else { askForKeyFrame(); return }
            waitingForKey = false
        }
        guard let session, let format, !slices.isEmpty else { return }

        // AVCC: each NAL unit with a 4-byte length in front, instead of a start code.
        var avcc = Data(capacity: slices.reduce(0) { $0 + $1.count + 4 })
        for s in slices {
            var len = UInt32(s.count).bigEndian
            withUnsafeBytes(of: &len) { avcc.append(contentsOf: $0) }
            avcc.append(s)
        }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: avcc.count,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: avcc.count, flags: kCMBlockBufferAssureMemoryNowFlag,
                                                 blockBufferOut: &block) == noErr, let block else { return }
        avcc.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: avcc.count) }
        var sample: CMSampleBuffer?
        var size = avcc.count
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
                                        sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
                                        sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return }
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard let self else { return }
            guard status == noErr, let image else { self.queue.async { self.askForKeyFrame() }; return }
            let size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
            self.lock.lock()
            self.latest = image
            self.latestChanged = true
            self.decoded += 1
            let resized = size != self.frameSize
            self.frameSize = size
            self.lock.unlock()
            if resized { DispatchQueue.main.async { self.onSize?(size) } }
        }
        if status != noErr { askForKeyFrame() }
    }

    private func makeSession() {
        if let s = session { VTDecompressionSessionInvalidate(s) }
        session = nil
        var fmt: CMVideoFormatDescription?
        let ok = sps.withUnsafeBytes { s in
            pps.withUnsafeBytes { p -> Bool in
                let ptrs = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault, parameterSetCount: 2,
                                                                           parameterSetPointers: ptrs, parameterSetSizes: sizes,
                                                                           nalUnitHeaderLength: 4, formatDescriptionOut: &fmt) == noErr
            }
        }
        guard ok, let fmt else { NSLog("LensDeck: PC stream: bad SPS/PPS"); return }
        format = fmt
        let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                    kCVPixelBufferMetalCompatibilityKey as String: true,
                                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        var s: VTDecompressionSession?
        guard VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: fmt, decoderSpecification: nil,
                                           imageBufferAttributes: attrs as CFDictionary, outputCallback: nil,
                                           decompressionSessionOut: &s) == noErr, let s else {
            NSLog("LensDeck: PC stream: no decoder"); return
        }
        VTSessionSetProperty(s, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = s
    }

    /// The NAL units in an Annex B byte stream (split at 00 00 01 / 00 00 00 01 start codes).
    static func nalUnits<D: DataProtocol>(_ stream: D) -> [Data] {
        let b = [UInt8](stream)
        var starts: [(at: Int, len: Int)] = []
        var i = 0
        while i + 2 < b.count {
            if b[i] == 0, b[i + 1] == 0 {
                if b[i + 2] == 1 { starts.append((i, 3)); i += 3; continue }
                if i + 3 < b.count, b[i + 2] == 0, b[i + 3] == 1 { starts.append((i, 4)); i += 4; continue }
            }
            i += 1
        }
        var units: [Data] = []
        for (n, s) in starts.enumerated() {
            let from = s.at + s.len, to = n + 1 < starts.count ? starts[n + 1].at : b.count
            if to > from { units.append(Data(b[from..<to])) }
        }
        return units
    }
}
