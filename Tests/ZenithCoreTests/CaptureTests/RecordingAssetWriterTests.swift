import Testing
import Foundation
import AVFoundation
import CoreVideo
import ImageIO
import Synchronization
@testable import ZenithCore

// The file writer fed with made-up frames and tones; every file goes to the temporary folder.

// Serialized: two tests hand the encoder more than it can take, which would make the others drop pictures.
@Suite("RecordingAssetWriterTests", .serialized)
struct RecordingAssetWriterTests {
    @Test("REC-18: the writer makes one video and one mixed audio track; trim and GIF export read it back")
    func writerTrimAndGIF() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("clip.mov")

        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [.microphone, .system])
        let start = 1000.0
        // Sound from before the first picture is dropped (there is no timeline yet).
        writer.appendAudio(.system, interleavedStereo: [Float](repeating: 0.1, count: 2048), hostSeconds: start - 1)
        #expect(!writer.hasStarted)

        var audioClock = 0
        for i in 0..<60 {
            let pixelBuffer = try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: UInt8((i * 4) % 256)))
            writer.appendVideo(pixelBuffer, hostSeconds: start + Double(i) / 30)
            // About 1/30 s of sound per frame from each source.
            while Double(audioClock) / 48_000 < Double(i + 1) / 30 {
                let tone = (0..<1024).flatMap { n -> [Float] in
                    let v = Float(sin(Double(audioClock + n) * 2 * .pi * 440 / 48_000) * 0.3)
                    return [v, v]
                }
                writer.appendAudio(.system, interleavedStereo: tone, hostSeconds: start + Double(audioClock) / 48_000)
                writer.appendAudio(.microphone, interleavedStereo: tone, hostSeconds: start + 0.004 + Double(audioClock) / 48_000)
                audioClock += 1024
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        let result = try await writer.finish(endHostSeconds: start + 2.0)
        #expect(abs(result.duration - 2.0) < 0.05)
        #expect(writer.videoFrameCount > 30)

        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1, "both sources are mixed into one track")
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2.0) < 0.1)
        #expect(try await RecordingExporter.videoSize(of: url) == CGSize(width: 128, height: 96))

        // Trim to the middle second.
        let trimmed = RecordingExporter.siblingURL(for: url, suffix: "trimmed", pathExtension: "mov")
        try await RecordingExporter.trim(url, range: TrimRange(start: 0.5, end: 1.5), to: trimmed)
        let trimmedDuration = try await RecordingExporter.duration(of: trimmed)
        #expect(abs(trimmedDuration - 1.0) < 0.1)
        #expect(FileManager.default.fileExists(atPath: url.path), "the original is kept")

        // GIF at 10 fps over the whole clip: 20 frames, no wider than the source.
        let gif = RecordingExporter.siblingURL(for: url, suffix: nil, pathExtension: "gif")
        let options = GIFExportOptions(maxWidth: 640, framesPerSecond: 10)
        try await RecordingExporter.exportGIF(url, range: TrimRange(start: 0, end: 2), options: options, to: gif)
        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == GIFFramePlan.make(range: TrimRange(start: 0, end: 2), options: options).times.count)
        let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(first.width == 128)
    }

    @Test("REC-19: a recording without a single frame is an error and leaves no file")
    func writerWithoutFrames() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-empty-\(UUID().uuidString).mp4")
        let writer = try RecordingAssetWriter(url: url, format: .mp4, width: 64, height: 64, codec: .h264, frameRate: 30, audioSources: [])
        await #expect(throws: ScreenRecordingError.noFramesRecorded) {
            _ = try await writer.finish(endHostSeconds: nil)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(
        "REC-22: When the file cannot be written any more it is reported, and what was written until then is kept",
        arguments: [RecordingFileFormat.mov, .mp4], [[], [RecordingAudioSource.system]]
    )
    func writerFailure(format: RecordingFileFormat, audio: [RecordingAudioSource]) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-failed-\(UUID().uuidString).\(format == .mp4 ? "mp4" : "mov")")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: format, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: audio)
        let failures = Counter()
        writer.onFailure = { _ in failures.increment() }
        for i in 0..<180 {
            writer.appendVideo(try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: UInt8(i))), hostSeconds: Double(i) / 30)
            writer.appendAudio(.system, interleavedStereo: Self.tone(frames: 1600), hostSeconds: Double(i) / 30)
            try await Task.sleep(for: .milliseconds(3))
        }
        #expect(failures.value == 0)

        // A picture from the past breaks the writer for good, as a full disk does.
        let frame = try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: 0))
        while try !writer.videoReceiver.appendImmediately(frame, with: .zero) {
            try await Task.sleep(for: .milliseconds(5))
        }
        for i in 0..<400 where failures.value == 0 {
            writer.appendVideo(frame, hostSeconds: 6 + Double(i) / 30)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(failures.value > 0)
        // Every sample refused after that reports it again.
        let reported = failures.value
        writer.appendVideo(frame, hostSeconds: 19)
        writer.appendAudio(.system, interleavedStereo: Self.tone(frames: 1600), hostSeconds: 19)
        #expect(failures.value == reported + 2)

        let result = try await writer.finish(endHostSeconds: 20)
        #expect(result.endedEarly?.isEmpty == false)
        #expect(result.duration >= 2 && result.duration < 7)
        #expect(try await AVURLAsset(url: url).load(.isPlayable))
    }

    @Test("REC-23: times strictly increase and the first picture is time zero")
    func writerTimes() async throws {
        let url = Self.temporaryFile("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [])
        let failures = Counter()
        writer.onFailure = { _ in failures.increment() }
        let frame = try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: 40))

        writer.appendVideo(frame, hostSeconds: 5000)
        #expect(writer.timelineStart == 5000)
        // The same moment again, and a picture from before: ignored, not handed to the writer (which they would break).
        try await Task.sleep(for: .milliseconds(100))
        writer.appendVideo(frame, hostSeconds: 5000)
        writer.appendVideo(frame, hostSeconds: 4999)
        #expect(writer.videoFrameCount == 1)
        writer.appendVideo(frame, hostSeconds: 5001)
        #expect(writer.videoFrameCount == 2)
        #expect(failures.value == 0)

        let result = try await writer.finish(endHostSeconds: 5002)
        #expect(result.endedEarly == nil)
        #expect(abs(result.duration - 2) < 0.001)
        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first)
        let range = try await track.load(.timeRange)
        #expect(range.start == .zero)
        #expect(abs(range.duration.seconds - 2) < 0.05)
    }

    @Test("REC-24: a picture the writer cannot take at once is dropped and not counted")
    func writerDropsPictures() async throws {
        let url = Self.temporaryFile("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 640, height: 480, codec: .h264, frameRate: 30, audioSources: [])
        let failures = Counter()
        writer.onFailure = { _ in failures.increment() }
        let frame = try #require(Self.solidPixelBuffer(width: 640, height: 480, gray: 90))
        // Far faster than any encoder: the calls come back instead of waiting.
        for i in 0..<600 {
            writer.appendVideo(frame, hostSeconds: Double(i) / 30)
        }
        #expect(writer.videoFrameCount > 0)
        #expect(writer.videoFrameCount < 600)
        #expect(failures.value == 0)
        let result = try await writer.finish(endHostSeconds: 20)
        #expect(result.endedEarly == nil)
        #expect(abs(result.duration - 20) < 0.001)
    }

    @Test("REC-25: sound the writer cannot take at once waits, in order, and all of it reaches the file")
    func writerKeepsSound() async throws {
        let url = Self.temporaryFile("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [.system])
        writer.appendVideo(try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: 0)), hostSeconds: 0)
        // Six ten-second steps, each louder than the one before. The writer takes about ten seconds of sound ahead.
        let tones = (1...6).map { Self.tone(frames: 4800, amplitude: 0.1 * Float($0)) }
        for i in 0..<600 {
            writer.queueAudio(tones[i / 100], startFrame: Int64(i) * 4800)
        }
        writer.flushPendingAudio()
        #expect(!writer.pendingAudio.isEmpty)
        #expect(writer.pendingAudio.count < 600, "what could be taken at once was")
        let times = writer.pendingAudio.map(\.presentationTimeStamp)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 })

        let result = try await writer.finish(endHostSeconds: nil)
        #expect(writer.pendingAudio.isEmpty)
        #expect(result.endedEarly == nil)
        #expect(abs(result.duration - 60) < 0.001)

        let file = try AVAudioFile(forReading: url)
        let rate = file.processingFormat.sampleRate
        #expect(abs(Double(file.length) / rate - 60) < 0.1)
        for step in 0..<6 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4800))
            file.framePosition = AVAudioFramePosition((Double(step) * 10 + 5) * rate)
            try file.read(into: buffer, frameCount: 4800)
            let samples = UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
            let peak = samples.map(abs).max() ?? 0
            #expect(abs(peak - 0.1 * Float(step + 1)) < 0.05, "step \(step) has peak \(peak)")
        }
    }

    @Test("REC-26: pictures arriving at the recording's pace are all taken, even while the sound track gets nothing")
    func writerRealTime() async throws {
        let url = Self.temporaryFile("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [.microphone])
        #expect(writer.inputs.count == 2)
        #expect(writer.inputs.allSatisfy { $0.mediaDataLocation == .sparselyInterleavedWithMainMediaData })
        for i in 0..<60 {
            writer.appendVideo(try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: UInt8(i))), hostSeconds: Double(i) / 30)
            try await Task.sleep(for: .milliseconds(33))
        }
        // With tight interleaving about one in four gets in; a busy machine may still drop a few.
        #expect(writer.videoFrameCount > 45)
        writer.cancel()
    }

    @Test("REC-31: while the screen stands still the sound goes to the file instead of piling up in memory")
    func writerStillScreen() async throws {
        let url = Self.temporaryFile("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [.system])
        writer.appendVideo(try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: 0)), hostSeconds: 0)
        // Thirty seconds, three times what a writer that waits for the next picture takes.
        let tone = Self.tone(frames: 4800, amplitude: 0.3)
        for i in 0..<300 {
            writer.queueAudio(tone, startFrame: Int64(i) * 4800)
            writer.flushPendingAudio()
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(writer.pendingAudio.count < 100)
        let result = try await writer.finish(endHostSeconds: nil)
        #expect(result.endedEarly == nil)
        #expect(abs(result.duration - 30) < 0.001)
    }

    @Test(
        "REC-32: every format and codec makes a complete file, with and without sound",
        arguments: [(RecordingFileFormat.mov, RecordingVideoCodec.h264), (.mov, .hevc), (.mp4, .h264), (.mp4, .hevc)], [[], [RecordingAudioSource.system]]
    )
    func writerFormats(file: (format: RecordingFileFormat, codec: RecordingVideoCodec), audio: [RecordingAudioSource]) async throws {
        let url = Self.temporaryFile(file.format == .mp4 ? "mp4" : "mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: file.format, width: 640, height: 480, codec: file.codec, frameRate: 30, audioSources: audio)
        let failures = Counter()
        writer.onFailure = { _ in failures.increment() }
        // Longer than two fragments, so the writer has to close some while it records.
        for i in 0..<150 {
            writer.appendVideo(try #require(Self.solidPixelBuffer(width: 640, height: 480, gray: UInt8(i))), hostSeconds: Double(i) / 30)
            writer.appendAudio(.system, interleavedStereo: Self.tone(frames: 1600), hostSeconds: Double(i) / 30)
            try await Task.sleep(for: .milliseconds(5))
        }
        let result = try await writer.finish(endHostSeconds: 5)
        #expect(failures.value == 0)
        #expect(result.endedEarly == nil)
        #expect(abs(result.duration - 5) < 0.001)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.load(.isPlayable))
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == audio.count)
    }

    @Test("REC-27: cancel deletes the unfinished file")
    func writerCancel() async throws {
        let url = Self.temporaryFile("mov")
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [.system])
        writer.appendVideo(try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: 0)), hostSeconds: 0)
        #expect(FileManager.default.fileExists(atPath: url.path))
        writer.cancel()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    // Off by default: when the writer fails while sound is being added, AVFoundation itself now and then crashes
    // (SIGSEGV under `AVAssetWriterInput.appendSampleBuffer`), which takes the whole test process with it. REC-22
    // covers a writer that failed before `finish`.
    @Test(
        "REC-30: a writer that fails just before or during finish ends early instead of raising",
        .enabled(if: ProcessInfo.processInfo.environment["ZENITH_AVFOUNDATION_CRASH"] == "1", "AVFoundation can crash here; set ZENITH_AVFOUNDATION_CRASH=1")
    )
    func writerFailsWhileFinishing() async throws {
        let url = Self.temporaryFile("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try RecordingAssetWriter(url: url, format: .mov, width: 128, height: 96, codec: .h264, frameRate: 30, audioSources: [.system])
        let frame = try #require(Self.solidPixelBuffer(width: 128, height: 96, gray: 7))
        for i in 0..<150 {
            writer.appendVideo(frame, hostSeconds: Double(i) / 30)
            try await Task.sleep(for: .milliseconds(3))
        }
        // More sound than the writer takes at once, so that finishing still has some to append.
        let tone = Self.tone(frames: 4800)
        for i in 0..<200 {
            writer.queueAudio(tone, startFrame: Int64(i) * 4800)
        }
        // Breaks the writer; it only notices later, so `finish` starts while the status still says it is writing.
        while try !writer.videoReceiver.appendImmediately(frame, with: .zero) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let result = try await writer.finish(endHostSeconds: 25)
        #expect(result.endedEarly?.isEmpty == false)
        #expect(result.duration >= 2)
    }

    // MARK: - The microphone tap, on an engine that renders without any audio device

    @Test("REC-28: without an input device the tap throws instead of raising")
    func microphoneWithoutDevice() throws {
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        // What `inputNode` reports without a device: no sample rate.
        var empty = AudioStreamBasicDescription()
        empty.mFormatID = kAudioFormatLinearPCM
        empty.mChannelsPerFrame = 1
        let format = try #require(AVAudioFormat(streamDescription: &empty))
        #expect(throws: ScreenRecordingError.streamFailed(RecordingAudioNotice.noMicrophoneDevice.message)) {
            try MicrophoneCapture.installTap(on: node, format: format) { _, _ in }
        }
    }

    @Test("REC-29: the tap delivers interleaved stereo at 48 kHz")
    func microphoneTap() async throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        engine.attach(player)
        try engine.connectNode(player, to: engine.mainMixerNode, format: format)

        let received = Mutex<[Float]>([])
        try MicrophoneCapture.installTap(on: player, format: format) { samples, _ in
            received.withLock { $0 += samples }
        }
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        input.frameLength = 44_100
        let data = try #require(input.floatChannelData)[0]
        for i in 0..<44_100 { data[i] = 0.25 }
        try engine.start()
        // In a synchronous closure: the async `scheduleBuffer` would wait for the buffer to be played.
        let schedule = { player.scheduleBuffer(input, completionHandler: nil) }
        schedule()
        try player.playAudio()
        let output = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096))
        for _ in 0..<10 {
            _ = try engine.renderOffline(4096, to: output)
        }
        // The tap runs on the engine's own thread.
        for _ in 0..<200 where received.withLock({ $0.count }) < 8192 {
            try await Task.sleep(for: .milliseconds(10))
        }
        player.stop()
        engine.stop()

        let samples = received.withLock { $0 }
        #expect(samples.count >= 8192 && samples.count.isMultiple(of: 2))
        #expect(stride(from: 0, to: samples.count, by: 2).allSatisfy { samples[$0] == samples[$0 + 1] })
        #expect(abs((samples.max() ?? 0) - 0.25) < 0.02)
    }

    // MARK: - Helpers

    static func solidPixelBuffer(width: Int, height: Int, gray: UInt8) -> CVReadOnlyPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, Int32(gray), CVPixelBufferGetBytesPerRow(buffer) * height)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        // SAFETY: made here and not written to again.
        nonisolated(unsafe) let made = buffer
        return CVReadOnlyPixelBuffer(unsafeBuffer: made)
    }

    static func temporaryFile(_ pathExtension: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("zenith-rec-\(UUID().uuidString).\(pathExtension)")
    }

    /// Interleaved stereo: a 440 Hz tone.
    static func tone(frames: Int, amplitude: Float = 0.3) -> [Float] {
        (0..<frames).flatMap { n -> [Float] in
            let value = sin(Float(n) * 2 * .pi * 440 / 48_000) * amplitude
            return [value, value]
        }
    }
}
