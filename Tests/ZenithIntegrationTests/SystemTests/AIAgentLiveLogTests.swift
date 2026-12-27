import Testing
import Foundation
@testable import ZenithCore

/// Reads this Mac's real agent logs, read-only, and prints only totals and states (never a line of a log).
/// Opt-in: `ZENITH_E2E_AI_AGENTS=1 swift test --filter AIAgentLiveLogTests`.
@Suite("AI agents: this Mac's real logs (opt-in, read-only)", .enabled(if: ProcessInfo.processInfo.environment["ZENITH_E2E_AI_AGENTS"] == "1"))
struct AIAgentLiveLogTests {
    @Test("AIA-E2E: Every installed tool's real files are read without being taken as unreadable")
    func testRealLogs() throws {
        let now = Date()
        for kind in AIAgentKind.allCases {
            let source = AIAgentMonitor.liveSource(kind)
            guard source.isInstalled() else {
                print("[AIA-E2E] \(kind.displayName): not installed")
                continue
            }
            var result = try source.update(changedPaths: nil, now: now)
            var passes = 1
            while result.hasMoreWork, passes < 500 {
                result = try source.update(changedPaths: [], now: now)
                passes += 1
            }
            let s = result.snapshot
            print("[AIA-E2E] \(kind.displayName): passes=\(passes) working=\(s.isWorking) project=\(s.projectName ?? "-") model=\(s.model ?? "-") today=\(s.todayUsage?.total ?? -1) session=\(s.sessionUsage?.total ?? -1) limits=\(s.limitsText ?? "-") sessionsToday=\(s.sessionsToday)")
            #expect(s.availability == .available)
        }
    }
}
