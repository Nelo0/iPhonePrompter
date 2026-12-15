import Accelerate
import AVFoundation
import CoreMedia

public typealias LevelSample = (rms: Float, peak: Float)

/// Decodes every channel, including non-interleaved USB receiver audio. The size of
/// AudioBufferList varies with the channel count; a stack-allocated one-buffer list
/// cannot hold planar stereo and must not be interpreted as digital silence.
public enum CaptureAudio {
    public static let outputSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    public static func pcmBuffer(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sample) else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        pcm.frameLength = AVAudioFrameCount(frames)
        let result = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(frames), into: pcm.mutableAudioBufferList)
        return result == noErr ? pcm : nil
    }

    /// Zero-allocation fast path for interleaved Float32 PCM sample buffers; falls back
    /// to `pcmBuffer` + `levels(_:)` for planar, integer, or segmented block buffers.
    public static func levels(from sample: CMSampleBuffer) -> LevelSample? {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return nil }
        let frames = CMSampleBufferGetNumSamples(sample)
        let channels = Int(asbd.mChannelsPerFrame)
        guard frames > 0, channels > 0 else { return nil }

        let isInterleavedFloat32 = asbd.mFormatID == kAudioFormatLinearPCM
            && asbd.mBitsPerChannel == 32
            && (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            && (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0
            && (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) == 0

        if isInterleavedFloat32, let block = CMSampleBufferGetDataBuffer(sample) {
            var lengthAtOffset = 0
            var totalLength = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            let status = CMBlockBufferGetDataPointer(
                block, atOffset: 0,
                lengthAtOffsetOut: &lengthAtOffset,
                totalLengthOut: &totalLength,
                dataPointerOut: &dataPointer
            )
            let sampleCount = frames * channels
            let neededBytes = sampleCount * MemoryLayout<Float>.size
            if status == kCMBlockBufferNoErr,
               let raw = dataPointer,
               lengthAtOffset >= neededBytes,
               Int(bitPattern: raw) % MemoryLayout<Float>.alignment == 0 {
                return raw.withMemoryRebound(to: Float.self, capacity: sampleCount) { ptr in
                    measureFloat32Contiguous(ptr, count: sampleCount)
                }
            }
        }

        guard let pcm = pcmBuffer(sample) else { return nil }
        return levels(pcm)
    }

    public static func levels(_ pcm: AVAudioPCMBuffer) -> LevelSample? {
        let frames = Int(pcm.frameLength)
        let channels = Int(pcm.format.channelCount)
        guard frames > 0, channels > 0 else { return nil }
        let stride = pcm.stride

        switch pcm.format.commonFormat {
        case .pcmFormatFloat32:
            guard let data = pcm.floatChannelData else { return nil }
            if pcm.format.isInterleaved {
                return measureFloat32Contiguous(data[0], count: frames * channels)
            }
            var sumSq: Double = 0
            var peak: Float = 0
            var allFinite = true
            for channel in 0..<channels {
                var chRMS: Float = 0
                var chPeak: Float = 0
                vDSP_rmsqv(data[channel], vDSP_Stride(stride), &chRMS, vDSP_Length(frames))
                vDSP_maxmgv(data[channel], vDSP_Stride(stride), &chPeak, vDSP_Length(frames))
                if chRMS.isFinite && chPeak.isFinite {
                    sumSq += Double(chRMS) * Double(chRMS)
                    if chPeak > peak { peak = chPeak }
                } else {
                    allFinite = false
                    break
                }
            }
            if allFinite {
                return (AudioLevels.toDB(Float(sqrt(sumSq / Double(channels)))), AudioLevels.toDB(peak))
            }
            return measureFloat32FiniteFallback(data: data, channels: channels, frames: frames, stride: stride)

        case .pcmFormatInt16:
            guard let data = pcm.int16ChannelData else { return nil }
            var sum: Double = 0
            var peak: Double = 0
            let scale = 1.0 / 32768.0
            for channel in 0..<channels {
                let ptr = data[channel]
                for frame in 0..<frames {
                    let v = Double(ptr[frame * stride]) * scale
                    sum += v * v
                    let a = abs(v)
                    if a > peak { peak = a }
                }
            }
            return (AudioLevels.toDB(Float(sqrt(sum / Double(frames * channels)))), AudioLevels.toDB(Float(peak)))

        case .pcmFormatInt32:
            guard let data = pcm.int32ChannelData else { return nil }
            var sum: Double = 0
            var peak: Double = 0
            let scale = 1.0 / 2147483648.0
            for channel in 0..<channels {
                let ptr = data[channel]
                for frame in 0..<frames {
                    let v = Double(ptr[frame * stride]) * scale
                    sum += v * v
                    let a = abs(v)
                    if a > peak { peak = a }
                }
            }
            return (AudioLevels.toDB(Float(sqrt(sum / Double(frames * channels)))), AudioLevels.toDB(Float(peak)))

        default:
            return nil
        }
    }

    private static func measureFloat32Contiguous(_ ptr: UnsafePointer<Float>, count: Int) -> LevelSample {
        var rms: Float = 0
        var peak: Float = 0
        vDSP_rmsqv(ptr, 1, &rms, vDSP_Length(count))
        vDSP_maxmgv(ptr, 1, &peak, vDSP_Length(count))
        if rms.isFinite && peak.isFinite {
            return (AudioLevels.toDB(rms), AudioLevels.toDB(peak))
        }
        var sum: Double = 0
        var maxPeak: Double = 0
        for i in 0..<count {
            let v = Double(ptr[i])
            guard v.isFinite else { continue }
            sum += v * v
            let a = abs(v)
            if a > maxPeak { maxPeak = a }
        }
        return (AudioLevels.toDB(Float(sqrt(sum / Double(count)))), AudioLevels.toDB(Float(maxPeak)))
    }

    private static func measureFloat32FiniteFallback(
        data: UnsafePointer<UnsafeMutablePointer<Float>>,
        channels: Int,
        frames: Int,
        stride: Int
    ) -> LevelSample {
        var sum: Double = 0
        var peak: Double = 0
        for channel in 0..<channels {
            let ptr = data[channel]
            for frame in 0..<frames {
                let v = Double(ptr[frame * stride])
                guard v.isFinite else { continue }
                sum += v * v
                let a = abs(v)
                if a > peak { peak = a }
            }
        }
        return (AudioLevels.toDB(Float(sqrt(sum / Double(frames * channels)))), AudioLevels.toDB(Float(peak)))
    }
}
