import AVFoundation
import CoreVideo
import Foundation
import Testing
@testable import ZenithCore

/// Sound as the two sources deliver it, through the converter, into the file writer with made-up pictures, then read
/// back. No screen and no microphone.
@Suite("RecordingPipelineTests")
struct RecordingPipelineTests {
    private func picture(width: Int, height: Int) throws -> CVReadOnlyPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        let made = try #require(buffer)
        CVPixelBufferLockBaseAddress(made, [])
        if let base = CVPixelBufferGetBaseAddress(made) {
            memset(base, 80, CVPixelBufferGetBytesPerRow(made) * height)
        }
        CVPixelBufferUnlockBaseAddress(made, [])
        // SAFETY: made here and not written to again.
        nonisolated(unsafe) let finished = made
        return CVReadOnlyPixelBuffer(unsafeBuffer: finished)
    }

    /// A 440 Hz tone on every channel, in a source's own format.
    private func tone(rate: Double, channels: AVAudioChannelCount, frames: Int) throws -> AVAudioPCMBuffer {
        let format: AVAudioFormat
        if channels <= 2 {
            format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        } else {
            let layout = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A))
            format = AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: layout)
        }
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = try #require(buffer.floatChannelData)
        for channel in 0..<Int(format.channelCount) {
            for frame in 0..<frames {
                data[channel][frame] = sin(Float(frame) * 2 * .pi * 440 / Float(rate)) * 0.3
            }
        }
        return buffer
    }

    private func peak(of file: AVAudioFile, at seconds: Double) throws -> Float {
        let rate = file.processingFormat.sampleRate
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_800))
        file.framePosition = AVAudioFramePosition(seconds * rate)
        try file.read(into: buffer, frameCount: 4_800)
        let data = try #require(buffer.floatChannelData)
        return UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)).map(abs).max() ?? 0
    }

    @Test(
        "A 44.1 kHz mono microphone and a 48 kHz surround system sound end up in one 48 kHz stereo track",
        arguments: [(RecordingFileFormat.mov, 320, 180), (.mp4, 182, 98)]
    )
    func convertedSound(format: RecordingFileFormat, width: Int, height: Int) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenith-pipeline-\(UUID().uuidString).\(format == .mp4 ? "mp4" : "mov")")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(
            url: url, format: format, width: width, height: height, codec: .h264, frameRate: 30,
            audioSources: [.system, .microphone])
        let frame = try picture(width: width, height: height)
        writer.appendVideo(frame, hostSeconds: 100)

        // The system sound is heard in the first second only, the microphone in the second only.
        let system = try tone(rate: 48_000, channels: 6, frames: 4_800)
        let microphone = try tone(rate: 44_100, channels: 1, frames: 4_410)
        let systemConverter = try #require(StereoPCMConverter(inputFormat: system.format))
        let microphoneConverter = try #require(StereoPCMConverter(inputFormat: microphone.format))
        var microphoneFrames = 0
        for chunk in 0..<20 {
            let time = 100 + Double(chunk) / 10
            if chunk < 10 {
                writer.appendAudio(.system, interleavedStereo: systemConverter.convert(system), hostSeconds: time)
            } else {
                let samples = microphoneConverter.convert(microphone)
                microphoneFrames += samples.count / 2
                writer.appendAudio(.microphone, interleavedStereo: samples, hostSeconds: time)
            }
            writer.appendVideo(frame, hostSeconds: time + 0.05)
        }
        #expect(abs(microphoneFrames - 48_000) < 1_000, "one second of 44.1 kHz is one second of 48 kHz")
        let result = try await writer.finish(endHostSeconds: 102)
        #expect(result.endedEarly == nil)
        #expect(abs(result.duration - 2) < 0.05)

        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.duration).seconds > 1.9)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(video.count == 1 && audio.count == 1)
        #expect(try await video.first?.load(.naturalSize) == CGSize(width: width, height: height))
        let descriptions = try await #require(audio.first).load(.formatDescriptions)
        let description = try #require(descriptions.first?.audioStreamBasicDescription)
        #expect(description.mSampleRate == 48_000 && description.mChannelsPerFrame == 2)

        let file = try AVAudioFile(forReading: url)
        #expect(try peak(of: file, at: 0.5) > 0.1, "the system sound")
        #expect(try peak(of: file, at: 1.5) > 0.2, "the microphone")
    }
}
