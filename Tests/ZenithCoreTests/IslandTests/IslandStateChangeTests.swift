import Foundation
import Observation
import Synchronization
import Testing
@testable import ZenithCore

/// `ZenithIslandState.onChange` is what the island's window follows: it is called inside the assignment, so the canvas
/// has grown before SwiftUI draws a page and the panel does not trail an expansion.
@MainActor
struct IslandStateChangeTests {
    /// What was reported, and what the state still held at that moment.
    private struct Call: Equatable {
        let change: ZenithIslandState.Change
        let wasExpanded: Bool
        let pageBefore: IslandPage?
    }

    private final class Log {
        var calls: [Call] = []
    }

    private func observed() -> (ZenithIslandState, Log) {
        let island = ZenithIslandState()
        let log = Log()
        island.onChange = { [unowned island] change in
            log.calls.append(Call(change: change, wasExpanded: island.isExpanded, pageBefore: island.page))
        }
        return (island, log)
    }

    private func presentation(expanded: Bool, alert: Bool = false, drop: Bool = false) -> ZenithIslandState.Change {
        .presentation(isExpanded: expanded, hasActiveAlert: alert, isDropTargeted: drop)
    }

    @Test("ISC-01: Expansion and the drop target are reported before they are stored, and only when they change")
    func testPresentationIsReportedInsideTheAssignment() {
        let (island, log) = observed()
        island.isExpanded = true
        island.isExpanded = true
        island.isDropTargeted = true
        island.isDropTargeted = true
        #expect(log.calls == [
            Call(change: presentation(expanded: true), wasExpanded: false, pageBefore: nil),
            Call(change: presentation(expanded: true, drop: true), wasExpanded: true, pageBefore: nil)
        ])
        #expect(island.presentation == presentation(expanded: true, drop: true))
    }

    @Test("ISC-02: A notice arriving and leaving is reported")
    func testAlertIsReported() {
        let (island, log) = observed()
        island.triggerAlert(icon: "bolt.fill", title: "Charging")
        island.dismissAlert()
        island.dismissAlert()
        #expect(log.calls.map(\.change) == [presentation(expanded: false, alert: true), presentation(expanded: false)])
    }

    @Test("ISC-03: A page opening from the closed island is reported before the island expands")
    func testPageIsReportedBeforeExpansion() {
        let (island, log) = observed()
        island.openPage(.system)
        island.openPage(.system)
        #expect(log.calls == [
            Call(change: .page(.system), wasExpanded: false, pageBefore: nil),
            Call(change: presentation(expanded: true), wasExpanded: false, pageBefore: .system)
        ])
    }

    @Test("ISC-04: Closing reports the collapse while the page is still there, then the page going")
    func testCloseOrder() {
        let (island, log) = observed()
        island.openPage(.tools)
        log.calls.removeAll()
        island.close()
        #expect(log.calls == [
            Call(change: presentation(expanded: false), wasExpanded: true, pageBefore: .tools),
            Call(change: .page(nil), wasExpanded: false, pageBefore: .tools)
        ])
    }

    @Test("ISC-05: The pointer and the hover swell are not the window's business")
    func testOtherStateIsNotReported() {
        let (island, log) = observed()
        island.isHovered = true
        island.isHoverEmphasized = true
        island.isRimLightVisible = true
        island.nowPlayingTrack = nil
        #expect(log.calls.isEmpty)
    }

    /// The canvas growing makes SwiftUI draw, and so read the state, in the middle of the report. When that was in the
    /// middle of the change too, the view kept what it had read: System in the dock seemed to do nothing.
    @Test("ISC-06: A view that draws during the report is told of the change it could not see yet")
    func testDrawingDuringTheReportIsNotTheLastWord() {
        func isToldAfterDrawing(
            _ read: @escaping @MainActor (ZenithIslandState) -> Void, _ change: (ZenithIslandState) -> Void
        ) -> Bool {
            let island = ZenithIslandState()
            let told = Told()
            var reports = 0
            island.onChange = { [unowned island] _ in
                reports += 1
                withObservationTracking { read(island) } onChange: { told.value.withLock { $0 = true } }
            }
            change(island)
            #expect(reports > 0)
            return told.value.withLock { $0 }
        }
        let page = isToldAfterDrawing({ _ = $0.page }, { $0.openPage(.system) })
        let expansion = isToldAfterDrawing({ _ = $0.isExpanded }, { $0.isExpanded = true })
        let dropTarget = isToldAfterDrawing({ _ = $0.isDropTargeted }, { $0.isDropTargeted = true })
        let alert = isToldAfterDrawing({ _ = $0.activeAlert }, { $0.activeAlert = IslandAlert(icon: "bolt.fill", title: "Charging") })
        #expect(page)
        #expect(expansion)
        #expect(dropTarget)
        #expect(alert)
    }

    private final class Told: Sendable {
        let value = Mutex(false)
    }
}
