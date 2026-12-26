import Foundation
import Synchronization
import Darwin
import ZenithFoundation

extension HardwareTelemetryService {
    // MARK: - Process Telemetry

    public func sampleProcesses(topLimit: Int = 5, filterSafeOnly: Bool = true) -> (topHogs: [ProcessTelemetry], zombies: [ProcessTelemetry]) {
        if let cached = processCache.withLock({ $0 }), Date().timeIntervalSince(cached.date) < 1.5 {
            return (Array(cached.topHogs.prefix(topLimit)), cached.zombies)
        }

        // The runner reads the output while `ps` is still running: waiting for exit first would hang for good once
        // the listing outgrows the 64 KiB pipe buffer (about 1,200 processes).
        guard let result = SystemCommand.processRunner("/bin/ps", ["-Aeo", "pid=,ppid=,state=,pcpu=,pmem=,rss=,comm=", "-r"]),
              result.status == 0 else {
            return ([], [])
        }
        let (hogs, zombies) = parseProcessOutput(result.output, topLimit: max(25, topLimit), filterSafeOnly: filterSafeOnly)
        processCache.withLock { $0 = ProcessSample(topHogs: hogs, zombies: zombies, date: Date()) }
        return (Array(hogs.prefix(topLimit)), zombies)
    }

    /// Invalidates cached process telemetry so subsequent queries fetch fresh data.
    public func invalidateProcessCache() {
        processCache.withLock { $0 = nil }
    }

    /// Determines whether a process is a user-facing application or user-space tool
    /// that can be safely terminated without destabilizing the macOS operating system.
    public static func isSafeToKillProcess(pid: Int, command: String = "") -> Bool {
        if pid <= 1 || pid == ProcessInfo.processInfo.processIdentifier {
            return false
        }

        var pathBuffer = [UInt8](repeating: 0, count: 4096)
        let length = pathBuffer.withUnsafeMutableBufferPointer { ptr in
            proc_pidpath(pid_t(pid), ptr.baseAddress, UInt32(ptr.count))
        }
        let path: String
        if length > 0 {
            let slice = pathBuffer.prefix(Int(length))
            path = String(decoding: slice, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        } else {
            path = command.trimmingCharacters(in: .whitespaces)
        }

        // 1. Critical system directories that must never be terminated
        let systemPrefixes = [
            "/System/",
            "/usr/libexec/",
            "/usr/sbin/",
            "/sbin/",
            "/Library/Apple/",
            "/Library/SystemExtensions/"
        ]
        if systemPrefixes.contains(where: { path.hasPrefix($0) }) {
            return false
        }

        // 2. Blacklisted core Apple system services & UI daemons
        let coreSystemNames: Set<String> = [
            "windowserver", "loginwindow", "dock", "finder", "systemuiserver",
            "controlcenter", "spotlight", "notificationcenter", "windowmanager",
            "coreaudiod", "bluetoothd", "wifid", "logd", "fseventsd", "powerd",
            "tccd", "trustd", "opendirectoryd", "securityd", "diskarbitrationd",
            "amfid", "syslogd", "notifyd", "kernelmanagerd", "hidd", "locationd",
            "sharingd", "airportd", "clocksyncd", "biomesyncd", "chronod",
            "distnoted", "cfprefsd", "nsurlsessiond", "containermanagerd",
            "runningboardd", "diagnosticd", "symptomd", "symptomsd", "contextstored",
            "rapportd", "identityservicesd", "secd", "accountsd", "callservicesd",
            "imagent", "suggestd", "coreduetd", "vtdecoderxpcservice",
            "vtencoderxpcservice", "mtlcompilerservice", "xprotectd", "bird",
            "cloudd", "fileproviderd", "geod", "passd", "pkd", "revisiond",
            "quicklookd", "spindump", "sysdiagnose", "secinitd", "neagent",
            "appleeventsd", "corespotlightd", "keychainsharingd", "usernoted",
            "viewbridgeauxiliary", "zenith", "goldengate"
        ]
        let nameLower = (path as NSString).lastPathComponent.lowercased()
        if coreSystemNames.contains(nameLower) || nameLower.hasPrefix("com.apple.") {
            return false
        }

        // 3. Positive verification: User applications, developer tools, or Homebrew binaries
        let userAllowedPrefixes = [
            "/Applications/",
            "/Users/",
            "/opt/homebrew/",
            "/usr/local/"
        ]
        if userAllowedPrefixes.contains(where: { path.hasPrefix($0) }) {
            return true
        }

        let safeDeveloperTools: Set<String> = [
            "node", "python", "python3", "ruby", "java", "cargo", "rustc", "go",
            "docker", "containerd", "language_server", "esbuild", "git", "ffmpeg",
            "dotnet", "ugrep", "rg", "npm", "yarn", "pnpm", "vite"
        ]
        if safeDeveloperTools.contains(nameLower) {
            return true
        }

        // Generic non-system executable not matching system keywords
        if !path.hasPrefix("/") && !nameLower.hasSuffix("d") && !nameLower.contains("system") && !nameLower.contains("apple") {
            return true
        }

        return false
    }

    /// - Parameter ownPID: Zenith's own process. Its children (the `ps` that took this very sample, the Now Playing
    ///   watcher, the proxy watchdog) are left out: the list showed "(ps)" as one of the busiest apps.
    public func parseProcessOutput(
        _ output: String,
        topLimit: Int = 5,
        filterSafeOnly: Bool = false,
        ownPID: Int = Int(ProcessInfo.processInfo.processIdentifier)
    ) -> (topHogs: [ProcessTelemetry], zombies: [ProcessTelemetry]) {
        var activeProcs: [ProcessTelemetry] = []
        var zombies: [ProcessTelemetry] = []

        let lines = output.components(separatedBy: .newlines)
        for line in lines {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 7 else { continue }

            guard let pid = Int(parts[0]),
                  let ppid = Int(parts[1]),
                  let cpu = Double(parts[3]),
                  let mem = Double(parts[4]),
                  let rssKB = Int64(parts[5]) else {
                continue
            }

            let state = String(parts[2])
            let commandParts = parts[6...]
            let rawCommand = commandParts.joined(separator: " ")
            let cleanName = (rawCommand as NSString).lastPathComponent

            let isZombie = state.contains("Z")
            if ppid == ownPID && !isZombie { continue }

            let proc = ProcessTelemetry(
                pid: pid,
                ppid: ppid,
                name: cleanName,
                command: rawCommand,
                cpuPercent: cpu,
                memoryPercent: mem,
                memoryBytes: rssKB * 1024,
                state: state,
                isZombie: isZombie
            )

            if isZombie {
                zombies.append(proc)
            } else {
                if filterSafeOnly && !Self.isSafeToKillProcess(pid: pid, command: rawCommand) {
                    continue
                }
                activeProcs.append(proc)
            }
        }

        // An app and its helpers are one row: Chrome's twenty renderers are "Google Chrome", not twenty busy names.
        activeProcs = ProcessGrouping.grouped(activeProcs)

        // Maintain top CPU hogs followed by heavy RAM consumers not already included
        var hogs: [ProcessTelemetry] = []
        var addedPIDs = Set<Int>()

        let topByCPU = activeProcs.sorted(by: { $0.cpuPercent > $1.cpuPercent })
        for proc in topByCPU {
            if hogs.count >= topLimit { break }
            hogs.append(proc)
            addedPIDs.insert(proc.pid)
        }

        let topByMem = activeProcs.sorted(by: { $0.memoryBytes > $1.memoryBytes })
        for proc in topByMem {
            if hogs.count >= topLimit { break }
            if !addedPIDs.contains(proc.pid) {
                hogs.append(proc)
                addedPIDs.insert(proc.pid)
            }
        }

        return (hogs, zombies)
    }

    /// Gracefully requests a process to terminate (SIGTERM).
    ///
    /// The safety check runs again here, against whatever owns the PID right now: the process list on screen can be
    /// seconds old, and by then the PID may belong to a system service.
    @discardableResult
    public func terminateProcess(pid: Int) -> Bool {
        invalidateProcessCache()
        guard Self.isSafeToKillProcess(pid: pid) else { return false }
        return sendSignal(SIGTERM, toProcess: pid)
    }

    /// Forcefully terminates a process immediately (SIGKILL), after the same fresh safety check.
    @discardableResult
    public func forceKillProcess(pid: Int) -> Bool {
        invalidateProcessCache()
        guard Self.isSafeToKillProcess(pid: pid) else { return false }
        return sendSignal(SIGKILL, toProcess: pid)
    }

    /// Asks the parent of a zombie to collect it (SIGCHLD). A zombie is already dead and cannot be killed;
    /// only its parent can reap it. Returns whether the signal was delivered.
    @discardableResult
    public func requestReap(of zombie: ProcessTelemetry) -> Bool {
        guard zombie.isZombie, zombie.ppid > 1 else { return false }
        return sendSignal(SIGCHLD, toProcess: zombie.ppid)
    }

    /// Terminates a process by PID with optional force flag (Clean Code F3 backwards-compatible facade).
    @discardableResult
    public func killProcess(pid: Int, force: Bool = false) -> Bool {
        force ? forceKillProcess(pid: pid) : terminateProcess(pid: pid)
    }

    private func sendSignal(_ signal: Int32, toProcess pid: Int) -> Bool {
        guard pid > 1 else { return false } // Guard against init / kernel
        return kill(pid_t(pid), signal) == 0
    }
}
