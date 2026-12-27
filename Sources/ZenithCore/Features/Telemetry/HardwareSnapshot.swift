import Foundation

/// CPU utilization and top resource consumers.
public struct CPUTelemetry: Sendable, Equatable {
    public let totalUsagePercent: Double
    public let userPercent: Double
    public let systemPercent: Double
    public let idlePercent: Double
    public let coreCount: Int
    public let topHogs: [ProcessTelemetry]
    public let zombieProcesses: [ProcessTelemetry]

    public init(
        totalUsagePercent: Double = 0.0,
        userPercent: Double = 0.0,
        systemPercent: Double = 0.0,
        idlePercent: Double = 100.0,
        coreCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        topHogs: [ProcessTelemetry] = [],
        zombieProcesses: [ProcessTelemetry] = []
    ) {
        self.totalUsagePercent = totalUsagePercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
        self.coreCount = coreCount
        self.topHogs = topHogs
        self.zombieProcesses = zombieProcesses
    }
}

/// macOS Darwin VM memory pressure level.
public enum MemoryPressureLevel: String, Sendable, Equatable {
    case normal = "Normal"
    case warning = "Warning"
    case critical = "Critical"
}

/// RAM utilization and pressure metrics.
public struct MemoryTelemetry: Sendable, Equatable {
    public let totalBytes: Int64
    public let usedBytes: Int64
    public let freeBytes: Int64
    public let activeBytes: Int64
    public let wiredBytes: Int64
    public let compressedBytes: Int64
    public let usedPercent: Double
    public let pressureLevel: MemoryPressureLevel

    public init(
        totalBytes: Int64 = 0,
        usedBytes: Int64 = 0,
        freeBytes: Int64 = 0,
        activeBytes: Int64 = 0,
        wiredBytes: Int64 = 0,
        compressedBytes: Int64 = 0,
        usedPercent: Double = 0.0,
        pressureLevel: MemoryPressureLevel = .normal
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.freeBytes = freeBytes
        self.activeBytes = activeBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.usedPercent = usedPercent
        self.pressureLevel = pressureLevel
    }
}

/// Battery status, wattage, and health metrics.
public struct BatteryTelemetry: Sendable, Equatable {
    public let hasBattery: Bool
    public let percentage: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let cycleCount: Int?
    public let condition: String
    public let wattage: Double?
    public let healthPercent: Int?
    public let timeRemainingMinutes: Int?

    /// Maximum battery capacity percentage (Health), matching macOS System Settings.
    public var maximumCapacityPercent: Int? {
        healthPercent
    }

    public init(
        hasBattery: Bool = false,
        percentage: Int = 100,
        isCharging: Bool = false,
        isPluggedIn: Bool = true,
        cycleCount: Int? = nil,
        condition: String = "Normal",
        wattage: Double? = nil,
        healthPercent: Int? = nil,
        timeRemainingMinutes: Int? = nil
    ) {
        self.hasBattery = hasBattery
        self.percentage = percentage
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.cycleCount = cycleCount
        self.condition = condition
        self.wattage = wattage
        self.healthPercent = healthPercent
        self.timeRemainingMinutes = timeRemainingMinutes
    }
}

/// Primary storage volume telemetry.
public struct DiskTelemetry: Sendable, Equatable {
    public let volumeName: String
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let usedBytes: Int64
    public let usedPercent: Double

    public init(
        volumeName: String = "Macintosh HD",
        totalBytes: Int64 = 0,
        freeBytes: Int64 = 0,
        usedBytes: Int64 = 0,
        usedPercent: Double = 0.0
    ) {
        self.volumeName = volumeName
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.usedBytes = usedBytes
        self.usedPercent = usedPercent
    }
}

/// Connected Bluetooth peripheral battery telemetry.
public struct BluetoothDeviceTelemetry: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let batteryPercent: Int
    public let deviceType: String
    public let isConnected: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        batteryPercent: Int,
        deviceType: String = "accessory",
        isConnected: Bool = true
    ) {
        self.id = id
        self.name = name
        self.batteryPercent = batteryPercent
        self.deviceType = deviceType
        self.isConnected = isConnected
    }

    public var icon: String {
        let lower = name.lowercased()
        if lower.contains("airpod") || lower.contains("headphone") || lower.contains("wh-") || lower.contains("buds") {
            return "headphones"
        } else if lower.contains("mouse") {
            return "mouse.fill"
        } else if lower.contains("keyboard") || lower.contains("keychron") {
            return "keyboard.fill"
        } else if lower.contains("trackpad") {
            return "hand.draw.fill"
        }
        return "wave.3.right.circle.fill"
    }
}

/// Consolidated snapshot of Mac hardware status.
public struct HardwareSnapshot: Sendable, Equatable {
    public let battery: BatteryTelemetry
    public let disk: DiskTelemetry
    public let cpu: CPUTelemetry
    public let memory: MemoryTelemetry
    public let bluetoothDevices: [BluetoothDeviceTelemetry]
    public let thermalState: String
    public let timestamp: Date

    public init(
        battery: BatteryTelemetry,
        disk: DiskTelemetry,
        bluetoothDevices: [BluetoothDeviceTelemetry] = [],
        timestamp: Date = Date()
    ) {
        self.battery = battery
        self.disk = disk
        self.cpu = CPUTelemetry()
        self.memory = MemoryTelemetry()
        self.bluetoothDevices = bluetoothDevices
        self.thermalState = "Nominal"
        self.timestamp = timestamp
    }

    public init(
        battery: BatteryTelemetry = BatteryTelemetry(),
        disk: DiskTelemetry = DiskTelemetry(),
        cpu: CPUTelemetry = CPUTelemetry(),
        memory: MemoryTelemetry = MemoryTelemetry(),
        bluetoothDevices: [BluetoothDeviceTelemetry] = [],
        thermalState: String = "Nominal",
        timestamp: Date = Date()
    ) {
        self.battery = battery
        self.disk = disk
        self.cpu = cpu
        self.memory = memory
        self.bluetoothDevices = bluetoothDevices
        self.thermalState = thermalState
        self.timestamp = timestamp
    }
}
