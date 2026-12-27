import AppKit
import Testing
import ZenithFoundation
@testable import ZenithUI

/// Reads the steps without running them: nothing here launches or quits anything.
@MainActor
@Suite("App lifecycle")
struct LifecycleTests {
    private let launch = AppComposition().launchSteps.map(\.name)
    private let quit = AppComposition().quitSteps.map(\.name)

    @Test("Launch runs its steps in this order")
    func launchOrder() {
        #expect(launch == [
            "log.launch", "gettingStarted.decide", "errors.presenter", "app.repositoryIcon", "app.activationPolicy",
            "app.automaticTermination", "settings.content", "menuBar.actions", "menuBar.icon", "system.activity",
            "clipboard.monitoring",
            "hotKeys", "shelf.files", "island", "systemProxy", "photoCleaner.scheduling", "cleaner.scheduledScan",
            "updates.dailyCheck", "keepAwake", "displays.observeScreenChanges", "displays.softwareDimming",
            "displays.follow", "virtualDisplay.restore", "claudeStatusLine.refresh", "cleaningMode",
            "snippets.expansion", "aiAgents.start", "gettingStarted.show"
        ])
    }

    @Test("Quit runs its steps in this order, and each has quit work")
    func quitOrder() {
        #expect(quit == [
            "log.quit", "cleaningMode", "systemProxy", "proxyServer", "keepAwake", "displays.softwareDimming",
            "photoCleaner.scheduling", "island", "shelf.files", "clipboard.monitoring", "menuBar.icon", "hotKeys",
            "snippets.expansion"
        ])
        #expect(AppComposition().quitSteps.allSatisfy { $0.stop != nil })
    }

    @Test("Constraints between the steps")
    func constraints() throws {
        func before(_ first: String, _ second: String, in names: [String]) throws -> Bool {
            try #require(names.firstIndex(of: first)) < #require(names.firstIndex(of: second))
        }
        #expect(try before("systemProxy", "proxyServer", in: quit))
        #expect(try before("shelf.files", "island", in: launch))
        #expect(try before("gettingStarted.decide", "settings.content", in: launch))
        #expect(try before("menuBar.actions", "menuBar.icon", in: launch))
        #expect(AppComposition().quitBlocker.name == "recording.finish")
        #expect(Set(launch).count == launch.count && Set(quit).count == quit.count)
    }

    @Test("The runner starts the launch list and stops the quit list, each in its order")
    func runner() {
        var events: [String] = []
        func step(_ name: String) -> LifecycleStep {
            LifecycleStep(name, start: { events.append("start \(name)") }, stop: { events.append("stop \(name)") })
        }
        let runner = LifecycleRunner(
            launchSteps: [step("a"), step("b")], quitSteps: [step("b"), step("c")],
            quitBlocker: QuitBlocker("none", isPending: { false }, finish: {})
        )
        runner.launch()
        runner.quit()
        #expect(events == ["start a", "start b", "stop b", "stop c"])
        #expect(runner.terminationReply { events.append("reply") } == .terminateNow)
        #expect(events.count == 4)
    }

    @Test("Pending work finishes before the app is told it may quit")
    func quitWaits() async {
        var events: [String] = []
        let (replies, continuation) = AsyncStream.makeStream(of: Void.self)
        let runner = LifecycleRunner(
            launchSteps: [], quitSteps: [],
            quitBlocker: QuitBlocker("work", isPending: { true }, finish: { events.append("finish") })
        )
        let answer = runner.terminationReply {
            events.append("reply")
            continuation.yield()
        }
        #expect(answer == .terminateLater)
        for await _ in replies { break }
        #expect(events == ["finish", "reply"])
    }

    @Test("An error notice shows the text for the user, not the private detail")
    func errorNotice() {
        var shown: [String] = []
        let present = AppComposition.errorPresenter { shown.append($0) }
        present(ErrorReport(
            category: .app, code: "test.code", operation: "testing", message: "For the user",
            privateDetail: "/Users/someone/secret", presentation: .notice
        ))
        #expect(shown == ["For the user"])
    }
}
