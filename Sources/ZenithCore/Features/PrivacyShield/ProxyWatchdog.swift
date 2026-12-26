import Foundation
import Synchronization
import ZenithFoundation

/// A small separate process that gets the user back online if Zenith dies while Privacy Shield is on.
///
/// The system proxy points at Zenith's listener; when Zenith is killed, crashes, or loses the disk image it ran from,
/// nothing is listening and every browser loses its connection until Zenith is opened again. The app cannot fix that
/// itself, because it is gone. This process outlives it: it waits for the app's PID to disappear, and then, only if the
/// proxy still points at Zenith's port and nothing is listening there, switches that proxy off. The next launch of
/// Zenith still restores the user's own earlier settings (`SystemProxyManager.recoverFromUncleanShutdown`).
///
/// It does not poll: its standard input is a pipe whose write end Zenith holds, so the shell's builtin `read` returns
/// the moment Zenith dies, however it dies, and nothing is launched while it lives. The read's timeout covers a write
/// end that some other process inherited; a pipe that is closed or broken while Zenith lives falls back to polling.
///
/// It runs `/bin/sh` with system tools only, none of which live on a volume that can go away, and it does nothing in
/// the cases where acting would be wrong: a normal quit (the proxy is already back), or a new Zenith that has taken
/// over the port.
public final class ProxyWatchdog: Sendable {
    /// Arguments: the app's PID, the shield's port, the network service name. Paths of the tools can be replaced with
    /// `NETWORKSETUP` and `NC` in the environment, and its waits with `WAIT_SECONDS` (whole seconds, one read of the
    /// pipe), `CHECK_SECONDS` (the polling fallback) and `SETTLE_SECONDS`; that is how the tests run it.
    static let script = """
    trap '' HUP INT
    pid="$1"; port="$2"; service="$3"
    networksetup="${NETWORKSETUP:-/usr/sbin/networksetup}"
    nc="${NC:-/usr/bin/nc}"
    interval="${CHECK_SECONDS:-2}"
    wait="${WAIT_SECONDS:-15}"
    while kill -0 "$pid" 2>/dev/null; do
      started=$SECONDS
      read -t "$wait" ignored 2>/dev/null
      kill -0 "$pid" 2>/dev/null || break
      # A full wait is the timeout. (bash 3.2 returns the same status for that and for a closed pipe.)
      waited=$((SECONDS - started))
      if [ "$waited" -gt 0 ] && [ "$waited" -ge $((wait - 1)) ]; then continue; fi
      # The pipe is gone while the app is still there. It closes a moment before a dying app's PID does, so look again
      # soon, then poll.
      sleep 0.2
      while kill -0 "$pid" 2>/dev/null; do sleep "$interval"; done
    done
    sleep "${SETTLE_SECONDS:-1}"
    # A Zenith that is listening on the port again (relaunched) owns the proxy now.
    if "$nc" -z 127.0.0.1 "$port" >/dev/null 2>&1; then exit 0; fi
    for kind in web secureweb; do
      info="$("$networksetup" "-get${kind}proxy" "$service" 2>/dev/null)"
      case "$info" in
        *"Enabled: Yes"*) ;;
        *) continue ;;
      esac
      printf '%s\\n' "$info" | grep -q '^Server: 127\\.0\\.0\\.1$' || continue
      printf '%s\\n' "$info" | grep -q "^Port: $port\\$" || continue
      "$networksetup" "-set${kind}proxystate" "$service" off
    done
    """

    /// The shell and the write end of its standard input. Nothing is ever written: the end being open is the message.
    private struct Running {
        let process: Process
        let pipeWriteEnd: Int32
    }

    private let running = Mutex<Running?>(nil)

    public init() {}

    /// Starts watching `appPID`. Replaces a watchdog started before.
    @discardableResult
    public func start(
        port: UInt16,
        service: String,
        appPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        environment: [String: String] = [:]
    ) -> Bool {
        stop()
        let shell = "/bin/sh"
        guard ExecutablePolicy.standard.permits(shell) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", Self.script, "zenith-watchdog", String(appPID), String(port), service]
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else {
            ErrorReporter.shared.report(
                POSIXError(POSIXErrorCode(rawValue: errno) ?? .EMFILE),
                operation: "Starting the proxy watchdog", category: .privacyShield, presentation: .logOnly
            )
            return false
        }
        // No other child of Zenith may inherit the write end: it would keep the pipe open after Zenith is gone.
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
        process.standardInput = FileHandle(fileDescriptor: ends[0], closeOnDealloc: false)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            close(ends[0])
            close(ends[1])
            ErrorReporter.shared.report(error, operation: "Starting the proxy watchdog", category: .privacyShield, presentation: .logOnly)
            return false
        }
        close(ends[0])
        self.running.withLock { $0 = Running(process: process, pipeWriteEnd: ends[1]) }
        return true
    }

    /// Ends the watchdog (the proxy was restored normally, so there is nothing left to guard).
    public func stop() {
        let stopped = running.withLock { running in
            let stopped = running
            running = nil
            return stopped
        }
        guard let stopped else { return }
        // Ended before the pipe is closed, so it never sees the pipe close under a living app.
        if stopped.process.isRunning { stopped.process.terminate() }
        close(stopped.pipeWriteEnd)
    }

    /// Whether the watchdog process is alive.
    public var isRunning: Bool {
        running.withLock { $0?.process.isRunning == true }
    }
}
