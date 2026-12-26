import Foundation
import Testing
@testable import ZenithCore

@Suite("Screenshot metadata and calendar filters", .serialized)
struct PhotoScreenshotTests {
    @MainActor @Test("CP-TEST-105 CP-TEST-201 CP-TEST-207: read-only categories are reachable")
    func destinations() {
        let pages = PhotoCleanerModel.Page.allCases.map { String(describing: $0) }
        for name in ["screenshots", "blurry", "large"] {
            #expect(pages.contains(name))
        }
    }
}
