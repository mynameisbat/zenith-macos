import Foundation
import ZenithFoundation

/// System disk volume storage telemetry.
public struct DiskSpaceInfo: Sendable, Equatable {
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let usedBytes: Int64

    public init(totalBytes: Int64, freeBytes: Int64, usedBytes: Int64) {
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.usedBytes = usedBytes
    }

    public var usedPercentage: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }

    public var formattedFree: String {
        SystemCleanerService.formatBytes(freeBytes)
    }

    public var formattedTotal: String {
        SystemCleanerService.formatBytes(totalBytes)
    }

    public var formattedUsed: String {
        SystemCleanerService.formatBytes(usedBytes)
    }
}

extension SystemCleanerService {
    // MARK: - Disk Space Telemetry

    public func refreshDiskSpace() {
        if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            let total = Int64(values.volumeTotalCapacity ?? 0)
            let free = values.volumeAvailableCapacityForImportantUsage ?? 0
            let used = max(0, total - free)
            self.diskInfo = DiskSpaceInfo(totalBytes: total, freeBytes: free, usedBytes: used)
        }
    }

    // MARK: - Memory Telemetry & Optimization

    public func refreshMemoryTelemetry() {
        self.memoryTelemetry = SystemMemoryTelemetry.current()
    }

    /// Flushes system QuickLook and DNS lookup caches, triggers in-process malloc zone pressure relief,
    /// and returns freed and available RAM bytes.
    @discardableResult
    public func optimizeMemory() async -> (freedBytes: UInt64, availableBytes: UInt64) {
        guard !isOptimizingMemory else {
            let current = SystemMemoryTelemetry.current()
            return (0, current.availableBytes)
        }
        isOptimizingMemory = true
        defer { isOptimizingMemory = false }

        let before = SystemMemoryTelemetry.current()

        // 1. In-process malloc zone pressure relief
        malloc_zone_pressure_relief(nil, 0)

        // 2. Flush system QuickLook cache and Directory Services cache
        // The runner drains both pipes before waiting and returns nil for a command that cannot start, so neither a
        // chatty child nor a missing binary can hang or crash this. (Waiting on a `Process` that never launched raises
        // an Objective-C exception Swift cannot catch.) Both are best-effort cache flushes: a failure only means less
        // was reclaimed, which the before/after figures already show.
        let runner = commandRunner
        await Task.detached(priority: .userInitiated) {
            _ = runner("/usr/bin/qlmanage", ["-r", "cache"])
            _ = runner("/usr/bin/dscacheutil", ["-flushcache"])
        }.value

        // Allow kernel virtual memory manager a moment to reclaim pages
        try? await Task.sleep(nanoseconds: 150_000_000)

        let after = SystemMemoryTelemetry.current()
        let freed: UInt64
        if after.usedBytes < before.usedBytes {
            freed = before.usedBytes - after.usedBytes
        } else if before.inactiveBytes > after.inactiveBytes {
            freed = before.inactiveBytes - after.inactiveBytes
        } else {
            freed = 0
        }

        self.memoryTelemetry = after
        return (freedBytes: freed, availableBytes: after.availableBytes)
    }
}
