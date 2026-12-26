import AVFoundation
import CoreMedia
import Synchronization

/// The microphone through `AVAudioEngine`, delivered as interleaved stereo 48 kHz with host-clock times.
/// Not `Sendable`: its owner starts and stops it; the tap runs on the engine's own thread and shares only the converter.
final class MicrophoneCapture {
    private let engine = AVAudioEngine()
    private let onSamples: @Sendable ([Float], Double) -> Void

    init(onSamples: @escaping @Sendable ([Float], Double) -> Void) {
        self.onSamples = onSamples
    }

    func start() throws {
        let input = engine.inputNode
        try Self.installTap(on: input, format: input.outputFormat(forBus: 0), onSamples: onSamples)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Throws instead of tapping when `format` is empty, which is what there is without an input device.
    static func installTap(on node: AVAudioNode, format: AVAudioFormat, onSamples: @escaping @Sendable ([Float], Double) -> Void) throws {
        // No input device: the format is empty and installing a tap would raise an exception.
        guard format.sampleRate > 0, format.channelCount > 0, let made = StereoPCMConverter(inputFormat: format) else {
            throw ScreenRecordingError.streamFailed(RecordingAudioNotice.noMicrophoneDevice.message)
        }
        let converter = Mutex(made)
        let sampleRate = format.sampleRate
        try node.installAudioTap(onBus: 0, bufferSize: 2048, format: format) { buffer, time in
            let samples = converter.withLock { $0.convert(AVAudioPCMBuffer(copying: buffer)) }
            guard !samples.isEmpty else { return }
            let hostSeconds: Double
            if time.isHostTimeValid {
                hostSeconds = AVAudioTime.seconds(forHostTime: time.hostTime)
            } else {
                hostSeconds = CMClockGetTime(CMClockGetHostTimeClock()).seconds - Double(buffer.frameLength) / sampleRate
            }
            onSamples(samples, hostSeconds)
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}
