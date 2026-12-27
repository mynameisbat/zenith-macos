import Foundation
import AVFoundation
import CoreMedia
import CoreGraphics
import ScreenCaptureKit
import Synchronization
import ZenithFoundation

/// The real recorder: ScreenCaptureKit for the picture and the system sound (macOS 13+), `AVAudioEngine` for the
/// microphone (every supported macOS), `RecordingAssetWriter` for the file. Zenith's own windows are left out of the
/// picture, except the ones the request names (the click rings).
public actor ScreenCaptureKitRecordingBackend: NSObject, ScreenRecordingBackend, SCStreamOutput, SCStreamDelegate {
    /// Every sample (picture, system sound, microphone) is handled on this queue. It is also the actor's executor, so
    /// the stream's callbacks append to the writer where they arrive, in order, without a hop.
    private nonisolated let queue = DispatchSerialQueue(label: "app.zenith.recording", qos: .userInitiated)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var stream: SCStream?
    private var writer: RecordingAssetWriter?
    private var microphone: MicrophoneCapture?
    private var systemConverter: StereoPCMConverter?
    private var systemConverterFormat: AVAudioFormat?
    private var streamStopped = false

    private let unexpectedStop = Mutex<(@Sendable (Error) -> Void)?>(nil)
    public nonisolated var onUnexpectedStop: (@Sendable (Error) -> Void)? {
        get { unexpectedStop.withLock { $0 } }
        set { unexpectedStop.withLock { $0 = newValue } }
    }

    public override init() {
        super.init()
    }

    public func start(_ request: RecordingRequest) async throws {
        guard CGPreflightScreenCaptureAccess() else { throw ScreenRecordingError.permissionDenied }
        guard stream == nil && writer == nil else { throw ScreenRecordingError.alreadyRecording }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let filter = try Self.makeFilter(for: request, content: content)

        let size = request.outputPixelSize
        let config = SCStreamConfiguration()
        config.width = size.width
        config.height = size.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(request.frameRate.rawValue))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = request.showsCursor
        config.queueDepth = 6
        config.scalesToFit = true
        if case .region(_, let rect) = request.target {
            config.sourceRect = rect
        }
        if case .window = request.target {
            // A window recording cannot include the click rings (they are separate windows); macOS draws its own.
            config.showMouseClicks = request.highlightsClicks
        }
        if request.audio.capturesSystemAudio {
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = Int(RecordingAssetWriter.audioSampleRate)
            config.channelCount = RecordingAssetWriter.audioChannels
        }

        let writer = try RecordingAssetWriter(
            url: request.outputURL,
            format: request.format,
            width: size.width,
            height: size.height,
            codec: request.codec,
            frameRate: request.frameRate.rawValue,
            audioSources: Array(request.audio.sources).sorted { $0.rawValue < $1.rawValue }
        )

        // A full disk ends the recording like a closed window does, instead of going on without writing anything.
        writer.onFailure = { [weak self] error in self?.onUnexpectedStop?(error) }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if request.audio.capturesSystemAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            }
        } catch {
            writer.cancel()
            throw ScreenRecordingError.streamFailed(error.localizedDescription)
        }

        self.writer = writer
        self.stream = stream
        streamStopped = false
        systemConverter = nil
        systemConverterFormat = nil

        do {
            try await stream.startCapture()
        } catch {
            self.stream = nil
            self.writer = nil
            writer.cancel()
            throw ScreenRecordingError.streamFailed(error.localizedDescription)
        }

        if request.audio.capturesMicrophone {
            let capture = await Self.startMicrophone { [weak self] samples, hostSeconds in
                guard let self else { return }
                self.queue.async {
                    self.assumeIsolated { $0.writer?.appendAudio(.microphone, interleavedStereo: samples, hostSeconds: hostSeconds) }
                }
            }
            // The recording may have been ended while the microphone was starting.
            guard self.writer === writer else {
                capture?.stop()
                return
            }
            microphone = capture
        }
    }

    /// Off the capture queue: starting the engine takes a moment, and pictures are arriving by now.
    @concurrent
    private static func startMicrophone(onSamples: @escaping @Sendable ([Float], Double) -> Void) async -> sending MicrophoneCapture? {
        let capture = MicrophoneCapture(onSamples: onSamples)
        // A missing or busy microphone does not stop the recording; the picture and system sound go on.
        do {
            try capture.start()
        } catch {
            ErrorReporter.shared.report(
                error, operation: "Starting the microphone; recording without it", category: .recording, presentation: .logOnly
            )
            return nil
        }
        return capture
    }

    public func stop() async throws -> RecordingResult {
        let endHostSeconds = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        guard let writer = await endCapture() else { throw ScreenRecordingError.notRecording }
        return try await writer.finish(endHostSeconds: endHostSeconds)
    }

    public func cancel() async {
        await endCapture()?.cancel()
    }

    /// Stops the microphone and the stream, then hands over the writer, which gets no further samples.
    @discardableResult
    private func endCapture() async -> RecordingAssetWriter? {
        let (stream, writer, microphone, alreadyStopped) = (self.stream, self.writer, self.microphone, streamStopped)
        microphone?.stop()
        if let stream, !alreadyStopped {
            try? await stream.stopCapture()
        }
        // Wait for samples already queued.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { continuation.resume() }
        }
        self.stream = nil
        self.writer = nil
        self.microphone = nil
        streamStopped = true
        return writer
    }

    // MARK: - Filter

    static func makeFilter(for request: RecordingRequest, content: SCShareableContent) throws -> SCContentFilter {
        switch request.target {
        case .window(let windowID):
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw ScreenRecordingError.targetNotFound
            }
            return SCContentFilter(desktopIndependentWindow: window)
        case .display(let displayID), .region(let displayID, _):
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw ScreenRecordingError.targetNotFound
            }
            let ownPID = ProcessInfo.processInfo.processIdentifier
            let ownApps = content.applications.filter { $0.processID == ownPID }
            let included = content.windows.filter { request.includedOwnWindowIDs.contains($0.windowID) }
            return SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: included)
        }
    }

    // MARK: - SCStreamOutput

    public nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // SAFETY: ScreenCaptureKit calls this on `queue`, the actor's executor (`assumeIsolated` traps otherwise), and
        // the buffer is used only inside this call.
        nonisolated(unsafe) let sample = sampleBuffer
        assumeIsolated { $0.append(sample, of: type) }
    }

    private func append(_ sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, let writer else { return }
        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer), let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            // SAFETY: a captured picture is not written to after ScreenCaptureKit delivers it.
            nonisolated(unsafe) let pixelBuffer = imageBuffer
            writer.appendVideo(CVReadOnlyPixelBuffer(unsafeBuffer: pixelBuffer), hostSeconds: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
        case .audio:
            guard writer.hasStarted, let pcm = StereoPCMConverter.pcmBuffer(from: sampleBuffer) else { return }
            if systemConverter == nil || systemConverterFormat != pcm.format {
                systemConverter = StereoPCMConverter(inputFormat: pcm.format)
                systemConverterFormat = pcm.format
            }
            guard let samples = systemConverter?.convert(pcm), !samples.isEmpty else { return }
            writer.appendAudio(.system, interleavedStereo: samples, hostSeconds: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
        default:
            break
        }
    }

    /// ScreenCaptureKit also sends "nothing changed" buffers without a picture; only complete frames are written.
    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let first = attachments.first,
              let rawStatus = first[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus) else { return false }
        return status == .complete
    }

    // MARK: - SCStreamDelegate

    public nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        ErrorReporter.shared.report(error, operation: "Recording stream stopped", category: .recording, presentation: .logOnly)
        let stopped = ObjectIdentifier(stream)
        Task { await self.streamDidStop(stopped, error: error) }
    }

    private func streamDidStop(_ stopped: ObjectIdentifier, error: Error) {
        guard let stream, ObjectIdentifier(stream) == stopped else { return }
        streamStopped = true
        onUnexpectedStop?(error)
    }
}

// MARK: - Microphone permission

/// Reads the microphone permission without asking, and asks only when told to. Without
/// `NSMicrophoneUsageDescription` in the Info.plist (`swift run`) asking would end the process, so it reports
/// `.unavailable` and never asks.
public struct AVMicrophoneAuthorizer: MicrophoneAuthorizing {
    public init() {}

    public static var canAsk: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil
    }

    public func currentAccess() -> MicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: return Self.canAsk ? .notDetermined : .unavailable
        @unknown default: return .denied
        }
    }

    public func requestAccess() async -> Bool {
        guard Self.canAsk else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}
