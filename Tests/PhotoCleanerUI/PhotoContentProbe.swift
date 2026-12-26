import Foundation
@testable import ZenithCore

/// Native acceptance run, separate from deterministic tests with injected Vision observations.
/// No library access, disk fixtures, URLs, OCR output or payloads in diagnostics.
@main
struct PhotoContentProbe {
    static func main() async {
        var failed = false
        for name in ["page", "QR", "Code128"] {
            guard let image = name == "page" ? PhotoContentFixtures.page() : PhotoContentFixtures.code(qr: name == "QR") else {
                print(name, "fixture unavailable")
                failed = true
                continue
            }
            do {
                let result = try await VisionEngineService.shared.analyze(image: image, options: PhotoContentAnalyzer.options)
                let content = PhotoContent(result)
                let matches = name == "page"
                    ? content.matches("don hang", .documents) && content.matches("store", .receipts)
                    : content.matches("", name == "QR" ? .qr : .barcodes)
                print(name, matches ? "passed" : "recognition mismatch")
                if !matches { failed = true }
            } catch {
                print(name, "Vision unavailable", (error as NSError).code)
                failed = true
            }
        }
        if failed { exit(1) }
    }
}
