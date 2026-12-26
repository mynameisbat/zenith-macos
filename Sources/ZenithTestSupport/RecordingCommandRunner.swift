import Foundation
import Synchronization
import ZenithFoundation

/// A `SystemCommandRunner` that runs nothing and remembers what it was asked to run, so tests can check which
/// system commands a service would issue without changing the machine they run on.
package final class RecordingCommandRunner: Sendable {
    package init() {}

    private struct State {
        var commands: [[String]] = []
        var failing: Set<String> = []
        var outputs: [String: String] = [:]
    }

    private let state = Mutex(State())

    /// Executable names (e.g. "killall") that should exit non-zero.
    package var failing: Set<String> {
        get { state.withLock { $0.failing } }
        set { state.withLock { $0.failing = newValue } }
    }

    /// Canned standard output per executable name.
    package var outputs: [String: String] {
        get { state.withLock { $0.outputs } }
        set { state.withLock { $0.outputs = newValue } }
    }

    /// Each entry is the executable's file name followed by its arguments.
    package var commands: [[String]] { state.withLock { $0.commands } }

    package func didRun(_ executableName: String, containing argument: String? = nil) -> Bool {
        commands.contains { $0.first == executableName && (argument == nil || $0.contains(argument!)) }
    }

    package var runner: SystemCommandRunner {
        { [self] executable, arguments in
            let name = URL(fileURLWithPath: executable).lastPathComponent
            return state.withLock {
                $0.commands.append([name] + arguments)
                return SystemCommandResult(
                    status: $0.failing.contains(name) ? 1 : 0,
                    output: $0.outputs[name] ?? "",
                    errorOutput: $0.failing.contains(name) ? "\(name): failed" : ""
                )
            }
        }
    }
}
