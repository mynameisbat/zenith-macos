import Foundation
import Synchronization
import IOKit
import IOKit.ps
import Darwin

/// Service providing real-time hardware telemetry: CPU load & Top Hogs, RAM & Pressure,
/// Battery health & Wattage, SSD capacity, and connected Bluetooth device levels.
public final class HardwareTelemetryService: Sendable {
    public static let shared = HardwareTelemetryService()

    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Behind a lock: the hub and the optimizer sample from different threads.
    private let previousCPUTicks = Mutex<host_cpu_load_info?>(nil)

    struct ProcessSample {
        let topHogs: [ProcessTelemetry]
        let zombies: [ProcessTelemetry]
        let date: Date
    }
    let processCache = Mutex<ProcessSample?>(nil)

    public init() {}

    /// Fetches a live snapshot of hardware metrics.
    public func fetchSnapshot() -> HardwareSnapshot {
        let battery = readBatteryTelemetry()
        let disk = readDiskTelemetry()
        let cpu = readCPUTelemetry(topLimit: 15)
        let memory = readMemoryTelemetry()
        let btDevices = readBluetoothPeripherals()
        let thermal = readThermalState()

        return HardwareSnapshot(
            battery: battery,
            disk: disk,
            cpu: cpu,
            memory: memory,
            bluetoothDevices: btDevices,
            thermalState: thermal,
            timestamp: Date()
        )
    }

    // MARK: - CPU & Process Telemetry

    public func readCPUTelemetry(topLimit: Int = 5) -> CPUTelemetry {
        let (totalPercent, userPercent, sysPercent, idlePercent) = sampleCPULoad()
        let (hogs, zombies) = sampleProcesses(topLimit: topLimit)

        return CPUTelemetry(
            totalUsagePercent: totalPercent,
            userPercent: userPercent,
            systemPercent: sysPercent,
            idlePercent: idlePercent,
            coreCount: ProcessInfo.processInfo.activeProcessorCount,
            topHogs: hogs,
            zombieProcesses: zombies
        )
    }

    /// The ticks counted between two readings. The kernel's 32-bit counters start again from 0 after some weeks (all
    /// cores add up in one), where a plain subtraction would crash.
    static func elapsedTicks(from earlier: UInt32, to later: UInt32) -> Double {
        Double(later &- earlier)
    }

    func sampleCPULoad() -> (total: Double, user: Double, system: Double, idle: Double) {
        // Held from the reading to storing it, so an older reading never follows a newer one.
        previousCPUTicks.withLock { previous in
            var cpuInfo = host_cpu_load_info()
            var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)

            let kerr = withUnsafeMutablePointer(to: &cpuInfo) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
                }
            }

            guard kerr == KERN_SUCCESS else {
                return (0.0, 0.0, 0.0, 100.0)
            }

            guard let prev = previous else {
                previous = cpuInfo
                return (0.0, 0.0, 0.0, 100.0)
            }

            let userTicks = Self.elapsedTicks(from: prev.cpu_ticks.0, to: cpuInfo.cpu_ticks.0)
            let sysTicks = Self.elapsedTicks(from: prev.cpu_ticks.1, to: cpuInfo.cpu_ticks.1)
            let idleTicks = Self.elapsedTicks(from: prev.cpu_ticks.2, to: cpuInfo.cpu_ticks.2)
            let niceTicks = Self.elapsedTicks(from: prev.cpu_ticks.3, to: cpuInfo.cpu_ticks.3)

            previous = cpuInfo

            let totalTicks = userTicks + sysTicks + idleTicks + niceTicks
            guard totalTicks > 0 else {
                return (0.0, 0.0, 0.0, 100.0)
            }

            let userPct = ((userTicks + niceTicks) / totalTicks) * 100.0
            let sysPct = (sysTicks / totalTicks) * 100.0
            let totalPct = userPct + sysPct
            let idlePct = (idleTicks / totalTicks) * 100.0

            return (
                min(100.0, max(0.0, totalPct)),
                min(100.0, max(0.0, userPct)),
                min(100.0, max(0.0, sysPct)),
                min(100.0, max(0.0, idlePct))
            )
        }
    }

    // MARK: - Memory Telemetry

    public func readMemoryTelemetry() -> MemoryTelemetry {
        let total = Int64(ProcessInfo.processInfo.physicalMemory)

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)

        let kerr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        let pageSize = Int64(getpagesize())

        var active: Int64 = 0
        var wired: Int64 = 0
        var compressed: Int64 = 0

        if kerr == KERN_SUCCESS {
            active = Int64(vmStats.active_count) * pageSize
            wired = Int64(vmStats.wire_count) * pageSize
            compressed = Int64(vmStats.compressor_page_count) * pageSize
        }

        let used = max(0, min(total, active + wired + compressed))
        let usedPercent = total > 0 ? (Double(used) / Double(total)) * 100.0 : 0.0

        var pressureVal: Int32 = 0
        var pSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureVal, &pSize, nil, 0)

        let level: MemoryPressureLevel
        switch pressureVal {
        case 2: level = .warning
        case 4: level = .critical
        default: level = .normal
        }

        return MemoryTelemetry(
            totalBytes: total,
            usedBytes: used,
            freeBytes: max(0, total - used),
            activeBytes: active,
            wiredBytes: wired,
            compressedBytes: compressed,
            usedPercent: usedPercent,
            pressureLevel: level
        )
    }

    // MARK: - Thermal State

    public func readThermalState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Nominal"
        }
    }

    // MARK: - Battery Telemetry

    /// - Parameter includingRegistry: whether to read the battery's registry entries too, for the cycle count, the
    ///   wattage and the health. They are two large dictionaries: a caller that only needs the charge leaves them out.
    public func readBatteryTelemetry(includingRegistry: Bool = true) -> BatteryTelemetry {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty else {
            // Desktop Mac (e.g. Mac mini, Mac Studio, Mac Pro) with no battery
            return BatteryTelemetry(hasBattery: false, percentage: 100, isCharging: false, isPluggedIn: true, cycleCount: nil, condition: "N/A")
        }

        var percent = 100
        var isCharging = false
        var isPlugged = true
        var condition = "Normal"
        var timeRemaining: Int? = nil

        for s in sources {
            if let desc = IOPSGetPowerSourceDescription(snapshot, s)?.takeUnretainedValue() as? [String: Any] {
                if let cur = desc[kIOPSCurrentCapacityKey] as? Int {
                    percent = cur
                }
                if let charging = desc[kIOPSIsChargingKey] as? Bool {
                    isCharging = charging
                } else if let chargingInt = desc[kIOPSIsChargingKey] as? Int {
                    isCharging = (chargingInt != 0)
                }
                if let state = desc[kIOPSPowerSourceStateKey] as? String {
                    isPlugged = (state == kIOPSACPowerValue)
                }
                if let cond = desc[kIOPSBatteryHealthKey] as? String {
                    condition = cond
                }
                if let rem = desc[kIOPSTimeToEmptyKey] as? Int, rem > 0 {
                    timeRemaining = rem
                }
            }
        }

        // Query IOKit AppleSmartBatteryPack & AppleSmartBattery for CycleCount, Voltage, Amperage, and Maximum Capacity / Health
        var cycleCount: Int? = nil
        var wattage: Double? = nil
        var healthPct: Int? = nil

        if includingRegistry {
            // 1. Query AppleSmartBatteryPack first (Apple Silicon M1/M2/M3/M4 on macOS 12+) for precise Maximum Capacity
            var packIter = io_iterator_t()
            if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSmartBatteryPack"), &packIter) == KERN_SUCCESS {
                let packService = IOIteratorNext(packIter)
                if packService != 0 {
                    var props: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(packService, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let dict = props?.takeRetainedValue() as? [String: Any],
                       let bData = dict["BatteryData"] as? [String: Any] {
                        let fcc = (bData["FccComp1"] as? Int) ?? (bData["NominalChargeCapacity"] as? Int) ?? (bData["FullChargeCapacity"] as? Int)
                        let design = bData["DesignCapacity"] as? Int
                        if let fcc = fcc, let design = design, design > 0 {
                            healthPct = min(100, max(0, Int((Double(fcc) / Double(design)) * 100.0)))
                        }
                    }
                    IOObjectRelease(packService)
                }
                IOObjectRelease(packIter)
            }

            // 2. Query AppleSmartBattery for CycleCount, Voltage, Amperage, and fallback Maximum Capacity
            var iterator = io_iterator_t()
            let matching = IOServiceMatching("AppleSmartBattery")
            if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
                let service = IOIteratorNext(iterator)
                if service != 0 {
                    var props: Unmanaged<CFMutableDictionary>?
                    if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                       let dict = props?.takeRetainedValue() as? [String: Any] {
                        if let cycles = dict["CycleCount"] as? Int {
                            cycleCount = cycles
                        }
                        if let volt = dict["Voltage"] as? Int {
                            // Voltage is in mV, InstantAmperage or Amperage is in mA
                            let amp = (dict["InstantAmperage"] as? Int) ?? (dict["Amperage"] as? Int) ?? 0
                            let signedAmp = Int32(truncatingIfNeeded: amp)
                            let watts = abs(Double(signedAmp) * Double(volt)) / 1_000_000.0
                            if watts > 0 && watts < 200 {
                                wattage = (watts * 10).rounded() / 10
                            }
                        }
                        if healthPct == nil,
                           let bData = dict["BatteryData"] as? [String: Any] {
                            let fcc = (bData["NominalChargeCapacity"] as? Int) ?? (bData["FullChargeCapacity"] as? Int)
                            let design = bData["DesignCapacity"] as? Int
                            if let fcc = fcc, let design = design, design > 0 {
                                healthPct = min(100, max(0, Int((Double(fcc) / Double(design)) * 100.0)))
                            }
                        }
                    }
                    IOObjectRelease(service)
                }
                IOObjectRelease(iterator)
            }
        }

        return BatteryTelemetry(
            hasBattery: true,
            percentage: percent,
            isCharging: isCharging,
            isPluggedIn: isPlugged,
            cycleCount: cycleCount,
            condition: condition,
            wattage: wattage,
            healthPercent: healthPct,
            timeRemainingMinutes: timeRemaining
        )
    }

    // MARK: - Disk Telemetry

    public func readDiskTelemetry(rootPath: String = "/") -> DiskTelemetry {
        let url = URL(fileURLWithPath: rootPath)
        guard let vals = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeNameKey
        ]) else {
            return DiskTelemetry()
        }

        let total = Int64(vals.volumeTotalCapacity ?? 0)
        let free = Int64(vals.volumeAvailableCapacityForImportantUsage ?? 0)
        let used = max(0, total - free)
        let percent = total > 0 ? (Double(used) / Double(total)) * 100.0 : 0.0
        let name = vals.volumeName ?? "Macintosh HD"

        return DiskTelemetry(
            volumeName: name,
            totalBytes: total,
            freeBytes: free,
            usedBytes: used,
            usedPercent: percent
        )
    }

    // MARK: - Bluetooth Peripherals

    public func readBluetoothPeripherals() -> [BluetoothDeviceTelemetry] {
        var devices: [BluetoothDeviceTelemetry] = []

        var iterator = io_iterator_t()
        let matching = IOServiceMatching("AppleDeviceManagementHIDEventService")
        if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
            var service = IOIteratorNext(iterator)
            while service != 0 {
                var props: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let dict = props?.takeRetainedValue() as? [String: Any] {
                    if let name = dict["Product"] as? String,
                       let battery = dict["BatteryPercent"] as? Int {
                        devices.append(BluetoothDeviceTelemetry(
                            name: name,
                            batteryPercent: battery,
                            isConnected: true
                        ))
                    }
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            IOObjectRelease(iterator)
        }

        return devices
    }
}
