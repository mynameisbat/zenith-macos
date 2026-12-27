import Foundation
import Synchronization
import Testing
import ZenithFoundation

@Suite("Error reporter")
struct ErrorReporterTests {
    private final class Sink: Sendable {
        let entries = Mutex<[(report: ErrorReport, level: ErrorReporter.LogLevel)]>([])
        var reports: [ErrorReport] { entries.withLock { $0.map(\.report) } }
        var levels: [ErrorReporter.LogLevel] { entries.withLock { $0.map(\.level) } }
        func reporter() -> ErrorReporter {
            ErrorReporter { report, level in self.entries.withLock { $0.append((report, level)) } }
        }
    }

    private struct PortInUse: ZenithError {
        let category = ZenithLog.Category.privacyShield
        let code = "proxy.port_in_use"
        let privateDetail: String? = "port 8080"
        let errorDescription: String? = "The port is in use."
    }

    private struct Plain: ZenithError {
        let category = ZenithLog.Category.app
        let code = "app.plain"
    }

    @MainActor
    private final class Presented {
        var reports: [ErrorReport] = []
    }

    /// Waits for the presenter's main actor jobs queued before this call.
    private func drainMainActor() async {
        await Task { @MainActor in }.value
    }

    @Test("A ZenithError brings its own category, code, message and detail")
    func zenithError() {
        let sink = Sink()
        sink.reporter().report(PortInUse(), operation: "start proxy", category: .app, presentation: .logOnly)
        #expect(sink.reports == [ErrorReport(
            category: .privacyShield, code: "proxy.port_in_use", operation: "start proxy",
            message: "The port is in use.", privateDetail: "port 8080"
        )])
        #expect(sink.levels == [.error])
        #expect(Plain().privateDetail == nil)
    }

    @Test("Another error is coded by domain and number, its description private")
    func systemError() throws {
        let sink = Sink()
        let error = NSError(domain: "test.domain", code: 7, userInfo: [NSLocalizedDescriptionKey: "No /Users/x/file"])
        sink.reporter().report(error, operation: "read", category: .cleaner, presentation: .notice)
        let report = try #require(sink.reports.first)
        #expect(report.category == .cleaner)
        #expect(report.code == "test.domain.7")
        #expect(report.message == "No /Users/x/file")
        #expect(report.privateDetail == "No /Users/x/file")
    }

    @Test("The presenter gets notices, on the main actor, and only the first presenter counts")
    @MainActor
    func presenter() async {
        let reporter = Sink().reporter()
        let first = Presented(), second = Presented()
        #expect(reporter.setPresenter { first.reports.append($0) })
        #expect(!reporter.setPresenter { second.reports.append($0) })

        await Task.detached {
            reporter.report(PortInUse(), operation: "quiet", category: .app, presentation: .logOnly)
            reporter.report(PortInUse(), operation: "loud", category: .app, presentation: .notice)
        }.value
        await drainMainActor()

        #expect(first.reports.map(\.operation) == ["loud"])
        #expect(second.reports.isEmpty)
    }

    @Test("A cancellation is logged at debug and never presented")
    @MainActor
    func cancellation() async {
        let sink = Sink()
        let reporter = sink.reporter()
        let presented = Presented()
        reporter.setPresenter { presented.reports.append($0) }

        let errors: [any Error] = [
            CancellationError(), URLError(.cancelled), NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        ]
        for error in errors {
            reporter.report(error, operation: "download", category: .updates, presentation: .notice)
        }
        await drainMainActor()

        #expect(presented.reports.isEmpty)
        #expect(sink.levels == [.debug, .debug, .debug])
        #expect(sink.reports.allSatisfy { $0.presentation == .logOnly })
    }

    @Test("Loggers exist for every category")
    func loggers() {
        for category in ZenithLog.Category.allCases {
            ZenithLog.logger(category).debug("test")
        }
    }
}
