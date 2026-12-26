import CoreGraphics
import Foundation
import Testing
import Vision

/// Whether Vision's accurate text recognition works on this machine.
///
/// GitHub's macOS 27 runner (a VM) refuses every accurate request at once with an empty Objective-C error, while fast
/// recognition and barcodes work. Tests that read text with the accurate level carry `.needsAccurateTextRecognition`,
/// which skips them there. Only on GitHub: on a Mac they always run, so a real breakage still fails. The probe calls
/// Vision directly, not `VisionEngineService`, so a fault in the engine cannot switch its own tests off, and they run on
/// GitHub again by themselves once its image can do this.
enum AccurateTextRecognition {
    static let isUsable: Bool = {
        guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] != nil else { return true }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let image = VisionTestImageGenerator.createTextImage(text: "PROBE", fontSize: 36)
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return true
        } catch {
            return false
        }
    }()
}

extension Trait where Self == ConditionTrait {
    static var needsAccurateTextRecognition: Self {
        .enabled(if: AccurateTextRecognition.isUsable, "Vision's accurate text recognition does not work on this runner")
    }
}
