import CoreMedia
import Foundation

/// Makes the audio sample buffers the writer appends: interleaved stereo Float32 PCM.
enum RecordingSampleBuffers {
    static func makeAudioFormat() -> CMAudioFormatDescription? {
        let channels = RecordingAssetWriter.audioChannels
        var asbd = AudioStreamBasicDescription(
            mSampleRate: RecordingAssetWriter.audioSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size * channels),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size * channels),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        return format
    }

    /// `samples` as a buffer whose first frame plays at `startFrame` on the file's 48 kHz timeline.
    static func makeAudioBuffer(samples: [Float], startFrame: Int64, format: CMAudioFormatDescription) -> CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>? {
        guard !samples.isEmpty, startFrame >= 0 else { return nil }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        return CMReadySampleBuffer(
            audioDataBuffer: CMReadOnlyDataBlockBuffer(data),
            formatDescription: format,
            sampleCount: samples.count / RecordingAssetWriter.audioChannels,
            presentationTimeStamp: CMTime(value: startFrame, timescale: CMTimeScale(RecordingAssetWriter.audioSampleRate))
        )
    }
}
