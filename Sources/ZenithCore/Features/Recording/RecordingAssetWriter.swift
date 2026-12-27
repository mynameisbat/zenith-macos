import Foundation
import AVFoundation
import CoreMedia
import CoreVideo

/// Writes the recording file: video frames as they arrive and one mixed stereo AAC track.
///
/// Times are host-clock seconds (what ScreenCaptureKit and `AVAudioEngine` both report). The first video frame is
/// time zero; sound from before it is dropped. Not thread-safe (and not `Sendable`): it stays in one isolation domain.
/// The backend calls it on its serial queue, and calls `finish` only after the stream and the microphone have stopped.
public final class RecordingAssetWriter {
    public static let audioSampleRate: Double = 48_000
    public static let audioChannels = 2

    private let writer: AVAssetWriter
    /// Not private so that a test can push a picture past the checks below and break the writer.
    let videoReceiver: AVAssetWriterInput.PixelBufferReceiver
    private let audioReceiver: AVAssetWriterInput.SampleBufferReceiver?
    /// The video input and, with sound, the audio input.
    let inputs: [AVAssetWriterInput]
    private var mixer: AudioTimelineMixer?
    private var audioFormat: CMAudioFormatDescription?
    /// Sound the writer could not take yet, oldest first. Never dropped.
    private(set) var pendingAudio: [CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>] = []

    /// Host time of the first video frame.
    public private(set) var timelineStart: Double?
    private var lastVideoTime: CMTime = .negativeInfinity
    private var lastAudioEnd: CMTime = .zero
    public private(set) var videoFrameCount = 0
    /// The file cannot be written any more (the disk is full). Called for every sample refused after that, so set it
    /// before the first one.
    var onFailure: (@Sendable (Error) -> Void)?
    public let url: URL

    public init(
        url: URL,
        format: RecordingFileFormat,
        width: Int,
        height: Int,
        codec: RecordingVideoCodec,
        frameRate: Int,
        audioSources: [RecordingAudioSource]
    ) throws {
        self.url = url
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: format == .mp4 ? .mp4 : .mov)
        // Without fragments the file has no index until it is finished: a full disk, a crash or a power cut would leave
        // nothing that plays. With them everything up to the last couple of seconds does.
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: RecordingGeometry.averageBitRate(width: width, height: height, frameRate: frameRate, codec: codec),
            AVVideoExpectedSourceFrameRateKey: frameRate,
            AVVideoMaxKeyFrameIntervalKey: frameRate * 2
        ]
        if format == .mp4, codec == .h264 {
            // AVFoundation cannot write reordered H.264 pictures to a fragmented MP4 whose tracks do not wait for each
            // other (`doNotWaitForOtherTracks`): the writer fails with -16341. MOV and HEVC are not affected.
            compression[AVVideoAllowFrameReorderingKey] = false
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        Self.doNotWaitForOtherTracks(videoInput)
        guard writer.canAdd(videoInput) else {
            throw ScreenRecordingError.writerFailed(String(localized: "The video cannot be written in this format."))
        }
        // Making a receiver adds the input to the writer.
        videoReceiver = writer.inputPixelBufferReceiver(for: videoInput, pixelBufferAttributes: nil)

        if audioSources.isEmpty {
            audioReceiver = nil
            inputs = [videoInput]
        } else {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: Self.audioSampleRate,
                AVNumberOfChannelsKey: Self.audioChannels,
                AVEncoderBitRateKey: 160_000
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            Self.doNotWaitForOtherTracks(input)
            guard writer.canAdd(input) else {
                throw ScreenRecordingError.writerFailed(String(localized: "The sound cannot be written in this format."))
            }
            audioReceiver = writer.inputReceiver(for: input)
            inputs = [videoInput, input]
            mixer = AudioTimelineMixer(sources: audioSources, channels: Self.audioChannels, sampleRate: Self.audioSampleRate)
            audioFormat = RecordingSampleBuffers.makeAudioFormat()
        }
        do {
            try writer.start()
        } catch {
            throw ScreenRecordingError.writerFailed(writer.error?.localizedDescription ?? String(localized: "The recording file could not be created."))
        }
    }

    /// Live tracks are written as they come: a screen that does not change sends no pictures, and a microphone may send
    /// nothing. By default the inputs wait for each other to interleave tightly, and `appendImmediately` then turns most
    /// pictures away, or keeps the sound waiting for the next picture.
    private static func doNotWaitForOtherTracks(_ input: AVAssetWriterInput) {
        input.mediaDataLocation = .sparselyInterleavedWithMainMediaData
    }

    public var hasStarted: Bool { timelineStart != nil }

    /// Whether samples can still be added; tells `onFailure` when the writer has given up.
    private func acceptsSamples() -> Bool {
        if writer.status == .failed { onFailure?(failure) }
        return writer.status == .writing
    }

    private var failure: ScreenRecordingError {
        .writerFailed(writer.error?.localizedDescription ?? String(localized: "The recording file could not be finished."))
    }

    /// Adds a video frame captured at `hostSeconds`. The first one starts the file's timeline. A frame the writer cannot
    /// take at once is dropped and not counted: live capture must not wait.
    public func appendVideo(_ pixelBuffer: CVReadOnlyPixelBuffer, hostSeconds: Double) {
        guard acceptsSamples() else { return }
        if timelineStart == nil {
            timelineStart = hostSeconds
            writer.startSession(atSourceTime: .zero)
        }
        guard let start = timelineStart else { return }
        let time = CMTime(seconds: hostSeconds - start, preferredTimescale: 600_000)
        guard time > lastVideoTime else { return }
        do {
            guard try videoReceiver.appendImmediately(pixelBuffer, with: time) else { return }
            lastVideoTime = time
            videoFrameCount += 1
        } catch {
            reportFailure(error)
        }
    }

    /// `appendImmediately` throws once the writer has failed (it returns `false` only while it is busy).
    private func reportFailure(_ error: Error) {
        onFailure?(writer.status == .failed ? failure : ScreenRecordingError.writerFailed(error.localizedDescription))
    }

    /// Adds interleaved stereo 48 kHz samples of one source, the first of them heard at `hostSeconds`.
    public func appendAudio(_ source: RecordingAudioSource, interleavedStereo samples: [Float], hostSeconds: Double) {
        guard acceptsSamples(), mixer != nil, let start = timelineStart else { return }
        let frame = AudioTimelineMixer.frame(forSeconds: hostSeconds, timelineStart: start, sampleRate: Self.audioSampleRate)
        mixer?.append(source, samples: samples, startFrame: frame)
        drainMixer(final: false)
        flushPendingAudio()
    }

    /// Finishes the file. `endHostSeconds` is when the user stopped, so a still last picture lasts until then.
    /// After a failure the result is what had been written until then, if that plays.
    public nonisolated(nonsending) func finish(endHostSeconds: Double?) async throws -> RecordingResult {
        guard let start = timelineStart, videoFrameCount > 0 else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw ScreenRecordingError.noFramesRecorded
        }
        guard writer.status == .writing else { return try await recoveredResult() }
        drainMixer(final: true)
        // The video track is closed first, so the writer does not hold the sound back waiting for more pictures.
        videoReceiver.finish()
        await appendPendingAudio()
        audioReceiver?.finish()

        var end = max(lastVideoTime, lastAudioEnd)
        if let endHostSeconds {
            end = max(end, CMTime(seconds: endHostSeconds - start, preferredTimescale: 600_000))
        }
        writer.endSession(atSourceTime: end)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else { return try await recoveredResult() }
        return RecordingResult(url: url, duration: end.seconds)
    }

    /// The fragments a failed writer left behind, or its error when they do not make a playable file.
    private nonisolated(nonsending) func recoveredResult() async throws -> RecordingResult {
        let failure = failure
        guard let (isPlayable, duration) = try? await AVURLAsset(url: url).load(.isPlayable, .duration),
              isPlayable, duration.seconds > 0 else { throw failure }
        return RecordingResult(url: url, duration: duration.seconds, endedEarly: failure.localizedDescription)
    }

    /// Stops writing and deletes the unfinished file.
    public func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Audio

    private func drainMixer(final: Bool) {
        guard var mixer else { return }
        while let chunk = mixer.drain(final: final) {
            queueAudio(chunk.samples, startFrame: chunk.startFrame)
            if final { break }
        }
        self.mixer = mixer
    }

    /// Puts mixed sound behind what is already waiting. Not private so that a test can queue more than the writer takes
    /// at once, which the mixer is too slow to do.
    func queueAudio(_ samples: [Float], startFrame: Int64) {
        if let audioFormat, let buffer = RecordingSampleBuffers.makeAudioBuffer(samples: samples, startFrame: startFrame, format: audioFormat) {
            pendingAudio.append(buffer)
        }
    }

    /// While recording: as much of the waiting sound as the writer takes at once, in order.
    func flushPendingAudio() {
        guard let audioReceiver else { return }
        do {
            while let next = pendingAudio.first, try audioReceiver.appendImmediately(CMReadySampleBuffer<CMSampleBuffer.DynamicContent>(next)) {
                pendingAudio.removeFirst()
                noteAppended(next)
            }
        } catch {
            reportFailure(error)
        }
    }

    /// At the end of the recording: all of the waiting sound, waiting for the writer as long as it takes.
    private nonisolated(nonsending) func appendPendingAudio() async {
        guard let audioReceiver else { return }
        while let next = pendingAudio.first {
            // It only throws when the writer has failed; `finish` then keeps what was written.
            guard (try? await audioReceiver.append(CMReadySampleBuffer<CMSampleBuffer.DynamicContent>(next))) != nil else { return }
            pendingAudio.removeFirst()
            noteAppended(next)
        }
    }

    private func noteAppended(_ buffer: CMReadySampleBuffer<CMReadOnlyDataBlockBuffer>) {
        lastAudioEnd = max(lastAudioEnd, CMTimeAdd(buffer.presentationTimeStamp, buffer.duration))
    }
}
