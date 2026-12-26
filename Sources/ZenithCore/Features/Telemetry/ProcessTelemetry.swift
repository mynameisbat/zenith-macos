import Foundation

/// Individual process resource footprint.
public extension ProcessTelemetry {
    /// The outermost app bundle the process runs from, e.g. "/Applications/Google Chrome.app" for one of Chrome's
    /// helpers, so a helper can be shown with its app's icon. Nil when the command is not inside an `.app`.
    var appBundlePath: String? {
        guard command.hasPrefix("/") else { return nil }
        if let range = command.range(of: ".app/") {
            return String(command[..<range.lowerBound]) + ".app"
        }
        if command.hasSuffix(".app") { return command }
        return nil
    }
}

public struct ProcessTelemetry: Identifiable, Sendable, Equatable {
    public let id: Int // pid
    public let pid: Int
    public let ppid: Int
    public let name: String
    public let command: String
    public let cpuPercent: Double
    public let memoryPercent: Double
    public let memoryBytes: Int64
    public let state: String
    public let isZombie: Bool
    /// How many processes this record stands for: 1, or more for an app together with its helpers
    /// (`ProcessGrouping`). Its CPU and memory are the sums.
    public let processCount: Int

    public init(
        pid: Int,
        ppid: Int = 1,
        name: String,
        command: String = "",
        cpuPercent: Double = 0.0,
        memoryPercent: Double = 0.0,
        memoryBytes: Int64 = 0,
        state: String = "S",
        isZombie: Bool = false,
        processCount: Int = 1
    ) {
        self.id = pid
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.command = command
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.memoryBytes = memoryBytes
        self.state = state
        self.isZombie = isZombie
        self.processCount = processCount
    }
}
