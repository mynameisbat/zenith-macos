import Foundation
import Synchronization
import Testing
import ZenithFoundation
@testable import ZenithCore
import ZenithTestSupport

/// Failures of real services, followed to the error reporter: the category and code that go to the log, and what a
/// notice would show the user (the private detail is for the log only).
@MainActor
@Suite("ServiceFailureReportingTests")
struct ServiceFailureReportingTests {
    private final class Log: Sendable {
        private let entries = Mutex<[ErrorReport]>([])
        var reports: [ErrorReport] { entries.withLock { $0 } }
        var reporter: ErrorReporter {
            ErrorReporter { [self] report, _ in entries.withLock { $0.append(report) } }
        }
    }

    private struct OfflineTransport: UpdateFeedTransport {
        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            throw URLError(.cannotFindHost, userInfo: [NSURLErrorFailingURLErrorKey: request.url as Any])
        }
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zenith-failure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Shelf: a changed file that cannot go to the Trash is kept and reported")
    func shelf() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let log = Log()
        let store = ShelfFileStore(root: root, errorReporter: log.reporter) { file in
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: file.path])
        }
        let file = try store.makeFolder().appendingPathComponent("edited.txt")
        try Data("a".utf8).write(to: file)
        store.noteArrival(of: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: file.path)

        store.discard(file)

        #expect(FileManager.default.fileExists(atPath: file.path))
        let report = try #require(log.reports.first)
        #expect(report.category == .island)
        #expect(report.code == "NSCocoaErrorDomain.\(CocoaError.fileWriteNoPermission.rawValue)")
        #expect(!report.message.contains(root.lastPathComponent))
    }

    @Test("Updates: a relaunch helper that cannot start is reported without the app's path")
    func relaunch() throws {
        let log = Log()
        // An environment beyond the system's limit: the program is not started.
        let helper = RelaunchHelper.start(
            appPath: "/private/nowhere/Zenith.app", pid: 1, timeoutSeconds: 1,
            environment: ["ZENITH_TOO_BIG": String(repeating: "x", count: 4_000_000)], errorReporter: log.reporter
        )
        #expect(helper == nil)
        let report = try #require(log.reports.first)
        #expect(report.category == .updates)
        #expect(report.code.hasPrefix("NSPOSIXErrorDomain."))
        #expect(!report.message.contains("nowhere"))
    }

    @Test("Settings: a damaged saved value is reported as such")
    func settings() throws {
        let defaults = try #require(TestDefaults.make("failure-reporting.\(UUID().uuidString)"))
        defaults.set(Data("junk".utf8), forKey: SettingsStore.Keys.hotkeyMappings)
        let log = Log()
        _ = SettingsStore(userDefaults: defaults, errorReporter: log.reporter)
        #expect(log.reports.map(\.category) == [.settings])
        #expect(log.reports.map(\.code) == ["NSCocoaErrorDomain.\(CocoaError.coderReadCorrupt.rawValue)"])
    }

    @Test("A notice for a failed update check or port list names no host and no path")
    func notices() async throws {
        let log = Log()
        let reporter = log.reporter
        var shown: [String] = []
        reporter.setPresenter { shown.append($0.message) }

        let feed = GitHubUpdateFeed(transport: OfflineTransport())
        let offline = await #expect(throws: UpdateFeedError.self) { try await feed.latestRelease() }
        reporter.report(try #require(offline), operation: "check for updates", category: .app, presentation: .notice)

        let listed = PortLister.list(
            includeUDP: false,
            runner: { _, _ in
                SystemCommandResult(status: 1, output: "", errorOutput: "lsof: WARNING: can't stat() /Users/someone/private")
            },
            control: SystemProcessControl()
        )
        guard case .failure(let failure) = listed else {
            Issue.record("lsof's error was not a failure")
            return
        }
        reporter.report(failure, operation: "list ports", category: .app, presentation: .notice)

        #expect(await waitUntil { shown.count == 2 })
        #expect(log.reports.map(\.category) == [.updates, .ports])
        #expect(log.reports.map(\.code) == ["updates.feed.offline", "ports.lsof_failed"])
        #expect(log.reports.last?.privateDetail?.contains("/Users/someone/private") == true)
        for message in shown {
            #expect(!message.contains("/"), "\(message)")
            #expect(!message.lowercased().contains("api.github.com"), "\(message)")
        }
    }
}
