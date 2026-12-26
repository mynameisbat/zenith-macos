import Foundation
import Synchronization
import ZenithCore
import ZenithFoundation

/// `hdiutil`: records every call; `attach` copies the template app to the mount point (as a mounted image would
/// show it) unless told to fail or to present an image without the app.
package final class FakeHdiutil: Sendable {
    private struct State {
        var commands: [[String]] = []
        var attachFails = false
        var imageHasApp = true
        var detachFails = false
    }

    private let state = Mutex(State())
    package var commands: [[String]] {
        get { state.withLock { $0.commands } }
        set { state.withLock { $0.commands = newValue } }
    }
    package var attachFails: Bool {
        get { state.withLock { $0.attachFails } }
        set { state.withLock { $0.attachFails = newValue } }
    }
    package var imageHasApp: Bool {
        get { state.withLock { $0.imageHasApp } }
        set { state.withLock { $0.imageHasApp = newValue } }
    }
    package var detachFails: Bool {
        get { state.withLock { $0.detachFails } }
        set { state.withLock { $0.detachFails = newValue } }
    }
    package let template: URL
    package init(template: URL) { self.template = template }

    package var attaches: [[String]] { commands.filter { $0.first == "attach" } }
    package var detaches: [[String]] { commands.filter { $0.first == "detach" } }

    package var runner: SystemCommandRunner {
        { [self] executable, arguments in
            state.withLock { $0.commands.append(arguments) }
            precondition(executable == "/usr/bin/hdiutil", "FakeHdiutil was asked to run \(executable)")
            switch arguments.first {
            case "attach":
                if attachFails { return SystemCommandResult(status: 1, output: "", errorOutput: "attach failed") }
                if imageHasApp, let index = arguments.firstIndex(of: "-mountpoint") {
                    let mountPoint = URL(fileURLWithPath: arguments[index + 1])
                    try? FileManager.default.copyItem(at: template, to: mountPoint.appendingPathComponent("Zenith.app"))
                }
                return SystemCommandResult(status: 0, output: "")
            case "detach":
                if let mountPoint = arguments.dropFirst().first {
                    // A real detach makes the volume's files disappear from the mount point.
                    try? FileManager.default.removeItem(at: URL(fileURLWithPath: mountPoint).appendingPathComponent("Zenith.app"))
                }
                return SystemCommandResult(status: detachFails ? 1 : 0, output: "")
            default:
                return SystemCommandResult(status: 1, output: "")
            }
        }
    }
}
