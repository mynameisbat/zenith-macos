import CoreGraphics
import Foundation
import Synchronization
import ZenithCore

/// Thread-safe mock implementation of VisionEngineProtocol for tests, previews, and simulated workflows.
public final class MockVisionEngineService: VisionEngineProtocol, Sendable {
    private struct State {
        var stubbedTextResult: VisionTextRecognitionResult?
        var stubbedBarcodeResults: [VisionBarcodeResult] = []
        var stubbedAnalysisResult: VisionAnalysisResult?
        var shouldThrowError: VisionEngineError?
        var recognizeTextCallCount = 0
        var detectBarcodesCallCount = 0
        var analyzeCallCount = 0
    }

    private let state = Mutex(State())

    public var stubbedTextResult: VisionTextRecognitionResult? {
        get { state.withLock { $0.stubbedTextResult } }
        set { state.withLock { $0.stubbedTextResult = newValue } }
    }
    public var stubbedBarcodeResults: [VisionBarcodeResult] {
        get { state.withLock { $0.stubbedBarcodeResults } }
        set { state.withLock { $0.stubbedBarcodeResults = newValue } }
    }
    public var stubbedAnalysisResult: VisionAnalysisResult? {
        get { state.withLock { $0.stubbedAnalysisResult } }
        set { state.withLock { $0.stubbedAnalysisResult = newValue } }
    }
    public var shouldThrowError: VisionEngineError? {
        get { state.withLock { $0.shouldThrowError } }
        set { state.withLock { $0.shouldThrowError = newValue } }
    }

    public var recognizeTextCallCount: Int { state.withLock { $0.recognizeTextCallCount } }

    public var detectBarcodesCallCount: Int { state.withLock { $0.detectBarcodesCallCount } }

    public var analyzeCallCount: Int { state.withLock { $0.analyzeCallCount } }

    public init() {}

    public func recognizeText(in image: CGImage, config: VisionTextConfig) async throws -> VisionTextRecognitionResult {
        state.withLock { $0.recognizeTextCallCount += 1 }

        if let error = shouldThrowError {
            throw error
        }
        return stubbedTextResult ?? VisionTextRecognitionResult(
            fullText: "",
            lines: [],
            executionDuration: 0.001,
            imageSize: CGSize(width: image.width, height: image.height)
        )
    }

    public func detectBarcodes(in image: CGImage, types: [VisionBarcodeType]) async throws -> [VisionBarcodeResult] {
        state.withLock { $0.detectBarcodesCallCount += 1 }

        if let error = shouldThrowError {
            throw error
        }
        return stubbedBarcodeResults
    }

    public func analyze(image: CGImage, options: VisionAnalysisOptions) async throws -> VisionAnalysisResult {
        state.withLock { $0.analyzeCallCount += 1 }

        if let error = shouldThrowError {
            throw error
        }
        return stubbedAnalysisResult ?? VisionAnalysisResult(
            textResult: stubbedTextResult ?? .empty,
            barcodes: stubbedBarcodeResults,
            executionDuration: 0.001
        )
    }
}
