import Foundation
import Testing
@testable import ZenithCore

/// The status line bridge, in a throwaway home: nothing here reads or changes this Mac's Claude Code settings.
@Suite("Claude Code status line bridge")
struct ClaudeCodeStatusLineBridgeTests {
    private final class Sandbox {
        let home: URL
        let bridge: ClaudeCodeStatusLineBridge

        init() {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("zenith-ccbridge-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            bridge = ClaudeCodeStatusLineBridge(home: home, directory: home.appendingPathComponent("Support/Bridge"))
        }

        deinit { try? FileManager.default.removeItem(at: home) }

        var settingsURL: URL { home.appendingPathComponent(".claude/settings.json") }

        func writeSettings(_ text: String) {
            try? FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: settingsURL)
        }

        func settings() -> [String: Any] {
            (try? Data(contentsOf: settingsURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }

        /// Runs the installed script as Claude Code would, with `input` on stdin; returns what it printed.
        func runScript(_ input: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", bridge.command]
            process.currentDirectoryURL = home
            let stdin = Pipe(), stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice
            try process.run()
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            let output = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static let now = Date(timeIntervalSince1970: 1_765_000_000)

    private static func statusLineJSON(fiveHour: Double = 42.6, sevenDay: Double = 12) -> String {
        let fiveReset = Int(now.timeIntervalSince1970) + 3_600
        let weekReset = Int(now.timeIntervalSince1970) + 86_400 * 3
        return """
        {"session_id":"s1","cwd":"/tmp/demo","model":{"id":"claude-opus-5-5","display_name":"Opus 5.5"},"output_style":null,\
        "cost":{"total_cost_usd":0.5},"rate_limits":{"five_hour":{"used_percentage":\(fiveHour),"resets_at":\(fiveReset)},\
        "seven_day":{"used_percentage":\(sevenDay),"resets_at":\(weekReset)}}}
        """
    }

    @Test("CCB-01: The limits file gives the 5-hour and weekly windows; a window past its reset, or unknown, is left out")
    func testParseLimits() {
        let now = Self.now
        let data = Data("""
        {"updated_at":1,"rate_limits":{"five_hour":{"used_percentage":42.5,"resets_at":\(Int(now.timeIntervalSince1970) + 60)},
        "seven_day":{"used_percentage":130,"resets_at":\(Int(now.timeIntervalSince1970) + 600)},
        "one_minute":{"used_percentage":5}}}
        """.utf8)
        let limits = ClaudeCodeStatusLineBridge.parseLimits(data, now: now)
        #expect(limits.map(\.windowMinutes) == [300, 10_080])
        #expect(limits.map(\.usedPercent) == [42.5, 100])
        #expect(limits.first?.shortLabel == "5h" && limits.last?.shortLabel == "Weekly")

        let expired = ClaudeCodeStatusLineBridge.parseLimits(data, now: now.addingTimeInterval(120))
        #expect(expired.map(\.windowMinutes) == [10_080])
        #expect(ClaudeCodeStatusLineBridge.parseLimits(Data("nope".utf8), now: now).isEmpty)
        #expect(ClaudeCodeStatusLineBridge.parseLimits(Data(#"{"rate_limits":{"five_hour":{"used_percentage":"x"}}}"#.utf8), now: now).isEmpty)
    }

    @Test("CCB-02: Without settings, installing creates them with the bridge, and removing takes it out again")
    func testInstallWithoutSettings() throws {
        let box = Sandbox()
        #expect(box.bridge.status() == .notInstalled)
        try box.bridge.install()
        #expect(box.bridge.status() == .installed)
        let line = box.settings()["statusLine"] as? [String: Any]
        #expect(line?["type"] as? String == "command")
        #expect(line?["command"] as? String == box.bridge.command)
        #expect(FileManager.default.isExecutableFile(atPath: box.bridge.scriptURL.path))

        try box.bridge.uninstall()
        #expect(box.settings()["statusLine"] == nil)
        #expect(!FileManager.default.fileExists(atPath: box.bridge.directory.path))
        #expect(box.bridge.status() == .notInstalled)
    }

    @Test("CCB-03: The user's own status line is saved, keeps running behind the bridge, and is put back exactly")
    func testInstallKeepsUserStatusLine() throws {
        let box = Sandbox()
        box.writeSettings(#"{"model":"opus","statusLine":{"type":"command","command":"cat >/dev/null; echo mine","padding":2},"env":{"A":"1"}}"#)
        try box.bridge.install()
        try box.bridge.install()  // twice: the first saved setting must survive

        let settings = box.settings()
        let line = settings["statusLine"] as? [String: Any]
        #expect(line?["command"] as? String == box.bridge.command)
        #expect(line?["padding"] as? Int == 2)
        #expect(settings["model"] as? String == "opus" && (settings["env"] as? [String: String]) == ["A": "1"])
        #expect(FileManager.default.fileExists(atPath: box.settingsURL.appendingPathExtension("zenith-backup").path))

        #expect(try box.runScript(Self.statusLineJSON()) == "mine")
        #expect(!box.bridge.rateLimits(now: Self.now).isEmpty, "the limits are kept even when the user's command prints the line")

        try box.bridge.uninstall()
        let restored = box.settings()["statusLine"] as? [String: Any]
        #expect(restored?["command"] as? String == "cat >/dev/null; echo mine")
        #expect(restored?["padding"] as? Int == 2)
    }

    @Test("CCB-04: A status line the user set after installing is reported and left alone on removal")
    func testReplacedByUser() throws {
        let box = Sandbox()
        try box.bridge.install()
        var settings = box.settings()
        settings["statusLine"] = ["type": "command", "command": "echo theirs"]
        box.writeSettings(String(decoding: try JSONSerialization.data(withJSONObject: settings), as: UTF8.self))
        #expect(box.bridge.status() == .replaced)

        try box.bridge.uninstall()
        #expect((box.settings()["statusLine"] as? [String: Any])?["command"] as? String == "echo theirs")
        #expect(box.bridge.status() == .notInstalled)
    }

    @Test("CCB-05: Settings that are not a JSON object are never rewritten")
    @MainActor
    func testUnreadableSettings() throws {
        let box = Sandbox()
        let text = "{ \"statusLine\": // a comment\n }"
        box.writeSettings(text)
        #expect(throws: ClaudeCodeStatusLineBridge.BridgeError.unreadableSettings) { try box.bridge.install() }
        #expect(String(decoding: try Data(contentsOf: box.settingsURL), as: UTF8.self) == text)

        var changes = 0
        let model = ClaudeCodeLimitsBridgeModel(bridge: box.bridge, onChange: { changes += 1 })
        model.setConnected(true)
        #expect(model.errorMessage != nil && !model.isConnected && changes == 0)
    }

    @Test("CCB-06: The script keeps only the limits, keeps the last ones when a reply has none, and prints model and limits")
    func testScript() throws {
        let box = Sandbox()
        try box.bridge.install()
        #expect(try box.runScript(Self.statusLineJSON()) == "Opus 5.5 · 5h 43% · 7d 12%")

        let saved = try Data(contentsOf: box.bridge.limitsURL)
        let object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
        #expect(Set(object.keys) == ["updated_at", "rate_limits"], "nothing but the limits is copied")
        #expect(box.bridge.rateLimits(now: Self.now).map(\.usedPercent) == [42.6, 12])

        // Before a session's first reply Claude Code sends no limits: the last ones stay.
        #expect(try box.runScript(#"{"model":{"display_name":"Opus 5.5"}}"#) == "Opus 5.5")
        #expect(box.bridge.rateLimits(now: Self.now).count == 2)

        _ = try box.runScript(Self.statusLineJSON(fiveHour: 80, sevenDay: 30))
        #expect(box.bridge.rateLimits(now: Self.now).map(\.usedPercent) == [80, 30])
    }

    @Test("CCB-07: The Claude Code source shows the bridge's limits and watches its folder")
    func testSourceUsesBridge() throws {
        let box = Sandbox()
        try box.bridge.install()
        _ = try box.runScript(Self.statusLineJSON())
        try FileManager.default.createDirectory(at: box.home.appendingPathComponent(".claude/projects"), withIntermediateDirectories: true)

        let source = JSONLinesAgentSource.claudeCode(home: box.home, limits: box.bridge, isProcessAlive: { _ in false })
        #expect(source.watchedPaths().contains(box.bridge.directory.path))
        let result = try source.update(changedPaths: nil, now: Self.now)
        #expect(result.snapshot.limitsText == "5h 43% · Weekly 12%")

        try box.bridge.uninstall()
        let after = try source.update(changedPaths: [], now: Self.now)
        #expect(after.snapshot.rateLimits.isEmpty)
    }

    @Test("CCB-08: The command quotes the script's path for the shell")
    func testShellQuoting() {
        #expect(ClaudeCodeStatusLineBridge.shellQuoted("/a b/it's.sh") == #"'/a b/it'\''s.sh'"#)
    }
}
