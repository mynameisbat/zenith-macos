import AppKit
import Testing
import ZenithCore
import ZenithTestSupport
@testable import ZenithUI

/// What text recognition puts on the clipboard. A private pasteboard and a mock engine: nothing is captured.
@MainActor
@Suite("ScreenOCRCoordinatorTests")
struct ScreenOCRCoordinatorTests {
    private final class Rig {
        let engine = MockVisionEngineService()
        let pasteboard = NSPasteboard.withUniqueName()
        var notices: [String] = []

        @MainActor
        func coordinator() -> ScreenOCRCoordinator {
            pasteboard.clearContents()
            pasteboard.setString("what was there", forType: .string)
            return ScreenOCRCoordinator(
                visionEngine: engine,
                captureController: CaptureOverlayController(
                    screenCaptureService: MockScreenCaptureService(), soundService: nil),
                pasteboard: pasteboard,
                notify: { message, _ in self.notices.append(String(localized: message)) }
            )
        }

        deinit { pasteboard.releaseGlobally() }
    }

    private func image() throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }

    private func text(_ string: String) -> VisionTextRecognitionResult {
        VisionTextRecognitionResult(fullText: string, lines: [], executionDuration: 0, imageSize: .zero)
    }

    private func barcode(_ payload: String) -> VisionBarcodeResult {
        VisionBarcodeResult(
            payload: payload, type: .qr, confidence: 1,
            boundingBox: VisionBoundingBox(x: 0, y: 0, width: 1, height: 1)
        )
    }

    @Test("Text and code payloads are copied together, trimmed, empty codes left out")
    func copies() async throws {
        let rig = Rig()
        let coordinator = rig.coordinator()
        rig.engine.stubbedTextResult = text("  Hello\nworld \n")
        rig.engine.stubbedBarcodeResults = [barcode(" https://example.com "), barcode("  ")]
        _ = await coordinator.process(image: try image())
        #expect(rig.pasteboard.string(forType: .string) == "Hello\nworld\nhttps://example.com")
        #expect(rig.notices == [String(localized: "Text Copied to Clipboard")])
    }

    @Test("Finding nothing, or failing, leaves the clipboard as it was and says so", arguments: [false, true])
    func nothing(fails: Bool) async throws {
        let rig = Rig()
        let coordinator = rig.coordinator()
        if fails { rig.engine.shouldThrowError = .recognitionFailed(reason: "engine") }
        _ = await coordinator.process(image: try image())
        #expect(rig.pasteboard.string(forType: .string) == "what was there")
        #expect(rig.notices == [String(localized: "No Text or QR Code Detected")])
    }

    @Test("A cancelled recognition is silent")
    func cancelled() async throws {
        let rig = Rig()
        let coordinator = rig.coordinator()
        rig.engine.shouldThrowError = .cancelled
        #expect(await coordinator.process(image: try image()) == nil)
        #expect(rig.pasteboard.string(forType: .string) == "what was there")
        #expect(rig.notices.isEmpty)
    }
}
