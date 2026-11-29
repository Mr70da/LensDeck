import AVFoundation
import MediaToolbox

/// Volume above 100% (like VLC's boost, up to 200%). AVPlayer's own volume stops at 1.0, so the extra
/// gain is applied by an audio processing tap on each audio track, with a soft limiter so loud parts
/// get compressed instead of clipping into crackle.
enum AudioBoost {
    /// Gain applied on top of AVPlayer's volume (1 = off). Read on the audio thread.
    static let gain: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 1)
        p.pointee = 1
        return p
    }()
    /// Whether the tap's sample format is 32-bit float (the only one we touch).
    fileprivate static let floatFormat: UnsafeMutablePointer<Bool> = {
        let p = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        p.pointee = false
        return p
    }()

    /// Volume 0…2 -> AVPlayer volume (≤ 1) plus boost gain (≥ 1).
    static func apply(volume: Float, to player: AVPlayer) {
        player.volume = min(volume, 1)
        gain.pointee = max(volume, 1)
    }

    /// Adds the boost to an item once its audio tracks are known.
    static func attach(to item: AVPlayerItem) {
        let asset = item.asset
        Task {
            guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return }
            let params: [AVAudioMixInputParameters] = tracks.compactMap { track in
                guard let tap = makeTap() else { return nil }
                let p = AVMutableAudioMixInputParameters(track: track)
                p.audioTapProcessor = tap
                return p
            }
            let mix = AVMutableAudioMix()
            mix.inputParameters = params
            nonisolated(unsafe) let finished: AVAudioMix = mix   // built here, only used on the main actor below
            await MainActor.run { item.audioMix = finished }
        }
    }

    /// Applies `gain` with a soft knee above 0.9 (so full-scale peaks bend instead of clipping).
    @inline(__always) static func process(_ x: Float, gain g: Float) -> Float {
        let y = x * g, a = abs(y)
        guard a > 0.9 else { return y }
        let limited = 0.9 + 0.1 * tanh((a - 0.9) / 0.1)
        return y < 0 ? -limited : limited
    }

    private static func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: nil,
            init: { _, _, storageOut in storageOut.pointee = nil },
            finalize: nil,
            prepare: { _, _, format in
                let f = format.pointee
                AudioBoost.floatFormat.pointee = f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
            },
            unprepare: nil,
            process: { tap, frames, _, bufferList, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, bufferList, flagsOut, nil, framesOut) == noErr else { return }
                let g = AudioBoost.gain.pointee
                guard g > 1.001, AudioBoost.floatFormat.pointee else { return }
                for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
                    guard let data = buffer.mData else { continue }
                    let samples = data.assumingMemoryBound(to: Float.self)
                    for i in 0..<Int(buffer.mDataByteSize) / MemoryLayout<Float>.size {
                        samples[i] = AudioBoost.process(samples[i], gain: g)
                    }
                }
            })
        // Newer SDKs hand back a managed tap; older ones (Xcode 16, macOS 15 SDK) an Unmanaged one.
        #if compiler(>=6.2)
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                         kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr else { return nil }
        return tap
        #else
        var tap: Unmanaged<MTAudioProcessingTap>?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                         kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr else { return nil }
        return tap?.takeRetainedValue()
        #endif
    }
}
