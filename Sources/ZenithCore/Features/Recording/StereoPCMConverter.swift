import AVFoundation
import CoreMedia

/// Turns any PCM buffer (the microphone's format, ScreenCaptureKit's) into interleaved stereo Float32 at 48 kHz.
/// Not thread-safe (and not `Sendable`); one per source, used from that source's thread.
public final class StereoPCMConverter {
    private let inputFormat: AVAudioFormat
    private let workFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    public init?(inputFormat: AVAudioFormat) {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else { return nil }
        self.inputFormat = inputFormat
        let channels = AVAudioChannelCount(min(2, inputFormat.channelCount))
        guard let work = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: RecordingAssetWriter.audioSampleRate, channels: channels, interleaved: false) else {
            return nil
        }
        workFormat = work
        if inputFormat.commonFormat == .pcmFormatFloat32, !inputFormat.isInterleaved,
           inputFormat.sampleRate == work.sampleRate, inputFormat.channelCount <= 2 {
            converter = nil
        } else {
            guard let made = AVAudioConverter(from: inputFormat, to: work) else { return nil }
            made.downmix = inputFormat.channelCount > 2
            converter = made
        }
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard buffer.frameLength > 0 else { return [] }
        let source: AVAudioPCMBuffer
        if let converter {
            let ratio = workFormat.sampleRate / inputFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: workFormat, frameCapacity: capacity) else { return [] }
            let feeder = OneShotFeeder(buffer)
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                feeder.next(status)
            }
            guard error == nil else { return [] }
            source = out
        } else {
            source = buffer
        }
        guard let data = source.floatChannelData else { return [] }
        let frames = Int(source.frameLength)
        let channels = (0..<Int(source.format.channelCount)).map { UnsafeBufferPointer(start: data[$0], count: frames) }
        return PCMInterleaver.interleavedStereo(channels, frameCount: frames)
    }

    /// Copies the PCM in a ScreenCaptureKit audio sample buffer into an `AVAudioPCMBuffer`.
    public static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}

/// Hands one buffer to `AVAudioConverter`, then says there is no more for now. The converter calls its input block
/// during `convert(to:error:withInputFrom:)`, on the calling thread.
private final class OneShotFeeder {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if let buffer {
            self.buffer = nil
            status.pointee = .haveData
            return buffer
        }
        status.pointee = .noDataNow
        return nil
    }
}
