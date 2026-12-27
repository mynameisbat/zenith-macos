import Foundation
import Observation
import ZenithFoundation

/// Where a tool's plan limits come from when its logs do not carry them.
public protocol AIAgentRateLimitProviding: AnyObject, Sendable {
    /// A folder whose changes mean the limits may have changed.
    var watchedPath: String? { get }
    /// The limits known at `now`; a window whose reset time has passed is left out.
    func rateLimits(now: Date) -> [AIAgentRateLimit]
}

/// Claude Code's plan limits, which it writes to no file: the only documented place it gives them out is the JSON it
/// sends a custom status line command (`rate_limits.five_hour` / `seven_day`, `used_percentage` 0–100 and
/// `resets_at` in epoch seconds; Pro and Max plans, after a session's first reply; code.claude.com/docs/en/statusline).
///
/// The bridge is a small `/bin/sh` script, installed only when the user asks, that Claude Code runs as its status line.
/// It copies `rate_limits` (nothing else from that JSON) into `limits.json` beside itself, then prints the status line:
/// the user's own command, if they had one (it gets the same JSON), else the model name and the limits. Installing
/// saves the user's `statusLine` setting and removing puts it back, unless they changed it since.
///
/// Everything lives in one folder (`Application Support/Zenith/ClaudeCodeStatusLine`), which `AIAgentMonitor` watches.
public final class ClaudeCodeStatusLineBridge: AIAgentRateLimitProviding {
    public static let shared = ClaudeCodeStatusLineBridge(
        home: URL(fileURLWithPath: NSHomeDirectory()),
        directory: defaultDirectory
    )

    public enum Status: Equatable, Sendable {
        case notInstalled
        case installed
        /// The bridge was installed, but Claude Code's `statusLine` now names another command.
        case replaced
    }

    public enum BridgeError: ZenithError, Equatable {
        /// `~/.claude/settings.json` is there but is not a JSON object: Zenith does not rewrite what it cannot read.
        case unreadableSettings
        case writeFailed(String)

        package var category: ZenithLog.Category { .aiAgents }

        package var code: String {
            switch self {
            case .unreadableSettings: return "ai_agents.status_line.unreadable_settings"
            case .writeFailed: return "ai_agents.status_line.write_failed"
            }
        }

        package var privateDetail: String? {
            if case .writeFailed(let file) = self { return file }
            return nil
        }

        public var errorDescription: String? {
            switch self {
            case .unreadableSettings:
                return String(localized: "~/.claude/settings.json is not valid JSON, so Zenith left it alone.")
            case .writeFailed:
                return String(localized: "Zenith could not change Claude Code's settings.")
            }
        }
    }

    public let settingsURL: URL
    public let directory: URL
    public var scriptURL: URL { directory.appendingPathComponent("status-line.sh") }
    public var limitsURL: URL { directory.appendingPathComponent("limits.json") }
    var previousCommandURL: URL { directory.appendingPathComponent("previous-command") }
    var stateURL: URL { directory.appendingPathComponent("installed.json") }

    private var fileManager: FileManager { .default }
    private let lock = NSLock()

    public init(home: URL, directory: URL) {
        self.settingsURL = home.appendingPathComponent(".claude/settings.json")
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("\(AppConfiguration.applicationSupportFolderName)/ClaudeCodeStatusLine", isDirectory: true)
    }

    /// The `statusLine.command` the bridge puts in Claude Code's settings: the script's path, quoted for the shell.
    public var command: String { Self.shellQuoted(scriptURL.path) }

    // MARK: Status

    public func status() -> Status {
        lock.withLock {
            let current = (try? readSettings())?.flatMap { Self.statusLineCommand(in: $0) }
            if current == command, fileManager.fileExists(atPath: scriptURL.path) { return .installed }
            return fileManager.fileExists(atPath: stateURL.path) ? .replaced : .notInstalled
        }
    }

    // MARK: Install and remove

    /// Writes the script and points Claude Code's status line at it. The user's own status line command, if any, is
    /// saved and keeps running behind the bridge. Installing twice keeps the first saved setting.
    public func install() throws {
        try lock.withLock {
            let settings = try readSettings() ?? [:]
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try writeScript()

            let existing = settings["statusLine"]
            let alreadyOurs = Self.statusLineCommand(in: settings) == command
            if !alreadyOurs {
                // What to put back on removal: the whole setting, or nothing when there was none.
                let state: [String: Any] = existing.map { ["previous": $0] } ?? [:]
                try writeJSON(state, to: stateURL)
                if let previous = existing as? [String: Any],
                   previous["type"] as? String == "command",
                   let previousCommand = previous["command"] as? String, !previousCommand.isEmpty {
                    try write(Data(previousCommand.utf8), to: previousCommandURL)
                } else {
                    try? fileManager.removeItem(at: previousCommandURL)
                }
            }

            var line: [String: Any] = ["type": "command", "command": command]
            if let previous = existing as? [String: Any], !alreadyOurs, let padding = previous["padding"] {
                line["padding"] = padding
            } else if alreadyOurs, let current = existing as? [String: Any] {
                line = current
            }
            var updated = settings
            updated["statusLine"] = line
            try writeSettings(updated, backingUp: !alreadyOurs)
        }
    }

    /// Puts back the status line the user had before (or none), if Claude Code still runs the bridge, and removes
    /// the bridge's folder. A status line the user set since is left alone.
    public func uninstall() throws {
        try lock.withLock {
            if let settings = try readSettings(), Self.statusLineCommand(in: settings) == command {
                var updated = settings
                let state = (try? Data(contentsOf: stateURL)).flatMap(AIAgentJSON.object)
                if let previous = state?["previous"] {
                    updated["statusLine"] = previous
                } else {
                    updated.removeValue(forKey: "statusLine")
                }
                try writeSettings(updated, backingUp: false)
            }
            try? fileManager.removeItem(at: directory)
        }
    }

    /// Rewrites the script if the bridge is installed (a newer Zenith may have changed it). Touches nothing else.
    public func refreshScriptIfInstalled() {
        lock.withLock {
            guard fileManager.fileExists(atPath: scriptURL.path),
                  (try? String(contentsOf: scriptURL, encoding: .utf8)) != Self.script else { return }
            do {
                try writeScript()
            } catch {
                ErrorReporter.shared.report(error, operation: "update the status line script", category: .aiAgents, presentation: .logOnly)
            }
        }
    }

    // MARK: Limits

    public var watchedPath: String? { directory.path }

    public func rateLimits(now: Date) -> [AIAgentRateLimit] {
        guard let data = try? Data(contentsOf: limitsURL), data.count < 64 * 1_024 else { return [] }
        return Self.parseLimits(data, now: now)
    }

    /// `{"updated_at": …, "rate_limits": {"five_hour": {"used_percentage": 42, "resets_at": 1765000000}, …}}`, as
    /// the script writes it. Unknown windows are skipped; a window past its reset time is over and left out.
    static func parseLimits(_ data: Data, now: Date) -> [AIAgentRateLimit] {
        guard let object = AIAgentJSON.object(data),
              let windows = object["rate_limits"] as? [String: Any] else { return [] }
        let known: [(key: String, minutes: Int)] = [("five_hour", 300), ("seven_day", 10_080)]
        return known.compactMap { key, minutes in
            guard let window = windows[key] as? [String: Any],
                  let used = (window["used_percentage"] as? NSNumber)?.doubleValue, used.isFinite else { return nil }
            let resetsAt = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            if let resetsAt, resetsAt <= now { return nil }
            return AIAgentRateLimit(windowMinutes: minutes, usedPercent: min(max(used, 0), 100), resetsAt: resetsAt)
        }
    }

    // MARK: The script

    /// Run by Claude Code with the status line JSON on stdin. Only `/bin/sh`, `/usr/bin/plutil` (which reads JSON)
    /// and `date`: nothing that may be missing on a Mac without developer tools.
    static let script = #"""
    #!/bin/sh
    # Zenith: hands Claude Code's plan limits to the Dynamic Island. Installed from Zenith's Settings; remove it there.
    # Keeps only "rate_limits" from the JSON Claude Code sends, in limits.json beside this script.
    dir=$(cd "$(dirname "$0")" && pwd)
    input=$(cat)
    pick() { printf '%s' "$input" | /usr/bin/plutil -extract "$1" "$2" -o - - 2>/dev/null; }
    limits=$(pick rate_limits json)
    if [ -n "$limits" ]; then
      tmp="$dir/.limits.$$"
      if (umask 077; printf '{"updated_at":%s,"rate_limits":%s}\n' "$(date +%s)" "$limits" > "$tmp"); then
        mv -f "$tmp" "$dir/limits.json"
      else
        rm -f "$tmp"
      fi
    fi
    if [ -s "$dir/previous-command" ]; then
      printf '%s' "$input" | /bin/sh -c "$(cat "$dir/previous-command")"
      exit $?
    fi
    line=$(pick model.display_name raw)
    for window in five_hour:5h seven_day:7d; do
      used=$(pick "rate_limits.${window%%:*}.used_percentage" raw)
      [ -n "$used" ] && line="${line:+$line · }${window#*:} $(LC_ALL=C printf '%.0f' "$used")%"
    done
    printf '%s\n' "$line"
    """#

    // MARK: Files

    private func writeScript() throws {
        try write(Data(Self.script.utf8), to: scriptURL)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
    }

    /// The settings as a dictionary, nil when the file does not exist; throws when it exists but is not a JSON object.
    private func readSettings() throws -> [String: Any]? {
        guard fileManager.fileExists(atPath: settingsURL.path) else { return nil }
        guard let data = try? Data(contentsOf: settingsURL) else { throw BridgeError.unreadableSettings }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BridgeError.unreadableSettings
        }
        return object
    }

    private func writeSettings(_ settings: [String: Any], backingUp: Bool) throws {
        try fileManager.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if backingUp, fileManager.fileExists(atPath: settingsURL.path) {
            let backup = settingsURL.appendingPathExtension("zenith-backup")
            try? fileManager.removeItem(at: backup)
            do {
                try fileManager.copyItem(at: settingsURL, to: backup)
            } catch {
                ErrorReporter.shared.report(error, operation: "back up Claude Code's settings", category: .aiAgents, presentation: .logOnly)
            }
        }
        try writeJSON(settings, to: settingsURL)
    }

    private func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data: Data
        do {
            data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw BridgeError.writeFailed(url.lastPathComponent)
        }
        try write(data + Data("\n".utf8), to: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw BridgeError.writeFailed(url.lastPathComponent)
        }
    }

    static func statusLineCommand(in settings: [String: Any]) -> String? {
        (settings["statusLine"] as? [String: Any])?["command"] as? String
    }

    /// `'…'`, with any `'` inside written as `'\''`.
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}

/// The Settings switch for the bridge: its state, and what went wrong the last time it was flipped.
@MainActor
@Observable
public final class ClaudeCodeLimitsBridgeModel {
    public private(set) var status: ClaudeCodeStatusLineBridge.Status = .notInstalled
    public private(set) var errorMessage: String?

    private let bridge: ClaudeCodeStatusLineBridge
    private let onChange: @MainActor () -> Void

    /// `onChange` runs after a successful install or removal (the app has the monitor look again). Nothing is read
    /// until `refresh()`: a view makes this on every `init`.
    public init(bridge: ClaudeCodeStatusLineBridge = .shared, onChange: @escaping @MainActor () -> Void = {}) {
        self.bridge = bridge
        self.onChange = onChange
    }

    public var isConnected: Bool { status == .installed }

    public func refresh() {
        let current = bridge.status()
        if current != status { status = current }
    }

    public func setConnected(_ connected: Bool) {
        do {
            if connected { try bridge.install() } else { try bridge.uninstall() }
            errorMessage = nil
            onChange()
        } catch ClaudeCodeStatusLineBridge.BridgeError.unreadableSettings {
            errorMessage = ClaudeCodeStatusLineBridge.BridgeError.unreadableSettings.errorDescription
        } catch {
            errorMessage = String(localized: "Zenith could not change Claude Code's settings.")
        }
        refresh()
    }
}
