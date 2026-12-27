import Testing
import Foundation
import CoreGraphics
import Synchronization
import ZenithTestSupport
@testable import ZenithCore

@Suite("LoupeSnapshotsTests")
@MainActor
struct LoupeSnapshotsTests {

    @Test("LOUPE-01: a recording selector takes no pictures; the others take one per display")
    func onlyWithALoupe() async {
        for (purpose, expected) in [(CaptureSelectionPurpose.recording, 0), (.screenshot, 2), (.scrolling, 2)] {
            let service = MockScreenCaptureService()
            let snapshots = LoupeSnapshots(service: service)
            snapshots.capture(for: purpose, displayIDs: [11, 12])
            await snapshots.waitForCaptures()
            #expect(service.captureMainDisplayCallCount == expected, "\(purpose)")
            #expect(snapshots.count == expected, "\(purpose)")
            snapshots.clear()
            #expect(snapshots.count == 0)
            #expect(snapshots.image(for: 11) == nil)
        }
    }

    @Test("LOUPE-02: a selector that ends during a capture keeps nothing and takes no more")
    func clearedInFlight() async {
        let service = GatedCaptureService()
        let snapshots = LoupeSnapshots(service: service)
        snapshots.capture(for: .screenshot, displayIDs: [11, 12, 13])
        var started = service.started.makeAsyncIterator()
        _ = await started.next()
        let running = Task { await snapshots.waitForCaptures() }
        await Task.yield()
        snapshots.clear()
        service.open()
        await running.value
        await Task.yield()
        #expect(snapshots.count == 0)
        #expect(service.captureCount == 1)
    }
}

/// Holds every capture until `open()`.
private final class GatedCaptureService: ScreenCaptureServiceProtocol, Sendable {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let gate: AsyncStream<Void>
    private let gateContinuation: AsyncStream<Void>.Continuation
    private let count = Mutex(0)

    var captureCount: Int { count.withLock { $0 } }

    init() {
        (started, startedContinuation) = AsyncStream.makeStream()
        (gate, gateContinuation) = AsyncStream.makeStream()
    }

    func open() { gateContinuation.finish() }

    private func capture() async -> CGImage {
        count.withLock { $0 += 1 }
        startedContinuation.yield()
        // Not ended by the caller's cancellation, like a real capture that is under way.
        let gate = gate
        await Task.detached { for await _ in gate {} }.value
        return MockScreenCaptureService.makeSyntheticPattern(width: 4, height: 4)
    }

    func captureMainDisplay() async throws -> CGImage { await capture() }
    func captureDisplay(displayID: CGDirectDisplayID) async throws -> CGImage { await capture() }
    func captureDisplayRegion(_ rect: CGRect, displayID: CGDirectDisplayID) async throws -> CGImage { await capture() }
}
