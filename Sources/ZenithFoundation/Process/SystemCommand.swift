import Foundation
import Synchronization

/// Exit status and captured output of a finished system command.
public struct SystemCommandResult: Sendable {
    public let status: Int32
    public let output: String
    public let errorOutput: String

    public init(status: Int32, output: String, errorOutput: String = "") {
        self.status = status
        self.output = output
        self.errorOutput = errorOutput
    }
}

/// Runs an executable and returns its result, or `nil` when it could not be launched.
/// Services take one of these so tests can stand in for `networksetup`, `lipo`, `codesign` and friends.
public typealias SystemCommandRunner = @Sendable (_ executable: String, _ arguments: [String]) -> SystemCommandResult?

/// A program that could not be started.
package struct ProcessLaunchError: ZenithError {
    package let executable: String
    package let reason: String

    package var category: ZenithLog.Category { .process }
    package var code: String { "process.launch_failed" }
    package var privateDetail: String? { "\(executable): \(reason)" }
    /// The system's own words. Only logged: callers see `nil` for a command that did not start.
    package var errorDescription: String? { reason }
}

public enum SystemCommand {
    private final class DataBox: Sendable {
        let data = Mutex(Data())
    }

    /// Runs a real process. Both output pipes are drained before waiting for exit, so a child that writes more than
    /// a pipe buffer holds (64 KiB) can never block forever.
    public static let processRunner: SystemCommandRunner = runner(policy: .standard)

    /// The real runner under another policy; tests use it to start helpers from temporary folders.
    package static func runner(policy: ExecutablePolicy) -> SystemCommandRunner {
        { executable, arguments in
            // A refused program is answered like one that could not be launched.
            guard policy.permits(executable) else { return nil }
            return run(executable, arguments)
        }
    }

    private static func run(_ executable: String, _ arguments: [String]) -> SystemCommandResult? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            ErrorReporter.shared.report(
                ProcessLaunchError(executable: "\(executable) \(arguments.first ?? "")", reason: error.localizedDescription),
                operation: "run a system command", category: .process, presentation: .logOnly
            )
            return nil
        }

        // The error pipe is drained on a dedicated thread, not a dispatch queue: this function blocks its caller, and
        // callers can be the very threads a shared queue would need to run on (many at once exhaust it and every
        // call then waits forever).
        let errorBox = DataBox()
        let errorDrained = DispatchSemaphore(value: 0)
        let errorReader = Thread {
            let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            errorBox.data.withLock { $0 = data }
            errorDrained.signal()
        }
        errorReader.start()
        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        errorDrained.wait()
        process.waitUntilExit()

        return SystemCommandResult(
            status: process.terminationStatus,
            output: String(decoding: outputData, as: UTF8.self),
            errorOutput: String(decoding: errorBox.data.withLock { $0 }, as: UTF8.self)
        )
    }
}
