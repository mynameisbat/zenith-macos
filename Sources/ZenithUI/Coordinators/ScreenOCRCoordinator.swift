import AppKit
import Foundation
import Observation
import CoreGraphics
import ZenithCore
import ZenithFoundation

/// Coordinates optical character recognition (OCR) and barcode/QR code detection from screen surfaces.
///
/// Connects screen capture overlays (`CaptureOverlayController`) with the Apple Vision framework engine
/// (`VisionEngineService`), copies results to the system clipboard (`NSPasteboard`), and notifies the user
/// via ephemeral HUD notifications (`ToastHUDController`).
@MainActor
@Observable
public final class ScreenOCRCoordinator {
    /// Shared singleton instance.
    public static let shared = ScreenOCRCoordinator()

    // MARK: - Injected Dependencies

    public let visionEngine: VisionEngineProtocol
    public let captureController: CaptureOverlayController
    public let pasteboard: NSPasteboard
    @ObservationIgnored private let notify: @MainActor (_ message: String.LocalizationValue, _ icon: String) -> Void

    // MARK: - State

    public private(set) var isProcessing: Bool = false
    public private(set) var lastResult: VisionAnalysisResult?

    // MARK: - Initialization

    public init(
        visionEngine: VisionEngineProtocol = VisionEngineService.shared,
        captureController: CaptureOverlayController = .shared,
        pasteboard: NSPasteboard = .general,
        notify: @escaping @MainActor (String.LocalizationValue, String) -> Void = {
            ToastHUDController.shared.show(message: $0, icon: $1)
        }
    ) {
        self.visionEngine = visionEngine
        self.captureController = captureController
        self.pasteboard = pasteboard
        self.notify = notify
    }

    // MARK: - Public Entry Points

    /// Starts interactive area capture overlay, performs OCR and barcode detection on the selected region,
    /// copies the recognized text/payload to the clipboard, and displays a toast notification.
    public func startAreaOCR(completion: (@MainActor @Sendable (VisionAnalysisResult?) -> Void)? = nil) {
        guard !captureController.isOverlayActive else {
            completion?(nil)
            return
        }

        captureController.startAreaCapture { [weak self] capturedImage in
            guard let self = self else {
                completion?(nil)
                return
            }
            guard let image = capturedImage else {
                // User cancelled or screen recording permission denied
                completion?(nil)
                return
            }

            Task { @MainActor in
                let result = await self.process(image: image)
                completion?(result)
            }
        }
    }

    /// Captures the full main display immediately, performs OCR and barcode detection,
    /// copies the recognized text/payload to the clipboard, and displays a toast notification.
    public func startFullscreenOCR(completion: (@MainActor @Sendable (VisionAnalysisResult?) -> Void)? = nil) {
        captureController.captureFullscreen { [weak self] capturedImage in
            guard let self = self else {
                completion?(nil)
                return
            }
            guard let image = capturedImage else {
                // Screen recording permission denied or capture failed
                completion?(nil)
                return
            }

            Task { @MainActor in
                let result = await self.process(image: image)
                completion?(result)
            }
        }
    }

    /// Cancels any active capture overlay.
    public func cancelOCR() {
        captureController.cancelCapture()
    }

    // MARK: - Processing Engine

    /// Analyzes a given CGImage for text and barcodes, copies results to pasteboard, and triggers HUD feedback.
    @discardableResult
    public func process(image: CGImage) async -> VisionAnalysisResult? {
        isProcessing = true
        defer { isProcessing = false }

        do {
            let options = VisionAnalysisOptions(
                recognizeText: true,
                detectBarcodes: true,
                textConfig: .default,
                barcodeTypes: VisionBarcodeType.allCases
            )

            let result = try await visionEngine.analyze(image: image, options: options)
            self.lastResult = result

            let text = result.textResult.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
            let barcodePayloads = result.barcodes
                .map { $0.payload.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let combinedString: String
            if !text.isEmpty && !barcodePayloads.isEmpty {
                combinedString = text + "\n" + barcodePayloads.joined(separator: "\n")
            } else if !text.isEmpty {
                combinedString = text
            } else if !barcodePayloads.isEmpty {
                combinedString = barcodePayloads.joined(separator: "\n")
            } else {
                // No text or barcodes found in image
                notify("No Text or QR Code Detected", SymbolName.noTextFound)
                return result
            }

            // Copy extracted string to pasteboard
            pasteboard.clearContents()
            pasteboard.setString(combinedString, forType: .string)

            // Trigger HUD toast confirmation
            notify("Text Copied to Clipboard", "doc.text.viewfinder")
            return result
        } catch is CancellationError {
            // Task was cancelled; return cleanly without fatal errors
            return nil
        } catch let error as VisionEngineError {
            switch error {
            case .cancelled:
                // Cancelled cleanly without fatal errors
                return nil
            default:
                ZenithLog.logger(.vision).error("Text recognition failed: \(String(describing: error), privacy: .private)")
                notify("No Text or QR Code Detected", SymbolName.noTextFound)
                return nil
            }
        } catch {
            ZenithLog.logger(.vision).error("Unexpected recognition error: \(String(describing: error), privacy: .private)")
            notify("No Text or QR Code Detected", SymbolName.noTextFound)
            return nil
        }
    }
}
