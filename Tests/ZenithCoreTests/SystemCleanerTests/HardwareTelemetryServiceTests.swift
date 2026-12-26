import Testing
import Foundation
@testable import ZenithCore

@Suite("Hardware Telemetry Service Suite")
struct HardwareTelemetryServiceTests {

    @Test("HW-01: Live hardware snapshot retrieves valid disk and battery metrics")
    func testHardwareSnapshot() {
        let service = HardwareTelemetryService()
        let snapshot = service.fetchSnapshot()

        // Disk must be readable on macOS
        #expect(snapshot.disk.totalBytes > 0)
        #expect(snapshot.disk.freeBytes > 0)
        #expect(!snapshot.disk.volumeName.isEmpty)
        #expect(snapshot.disk.usedPercent >= 0.0 && snapshot.disk.usedPercent <= 100.0)

        // Battery: either laptop (hasBattery=true, percentage 0-100) or desktop (hasBattery=false)
        if snapshot.battery.hasBattery {
            #expect(snapshot.battery.percentage >= 0 && snapshot.battery.percentage <= 100)
            if let cycles = snapshot.battery.cycleCount {
                #expect(cycles >= 0)
            }
            if let health = snapshot.battery.maximumCapacityPercent {
                #expect(health >= 0 && health <= 100)
                #expect(snapshot.battery.healthPercent == health)
            }
        } else {
            #expect(snapshot.battery.percentage == 100)
        }
    }

    @Test("HW-01B: BatteryTelemetry maximum capacity computation")
    func testBatteryMaximumCapacitySemanticAccessor() {
        let laptopBattery = BatteryTelemetry(
            hasBattery: true,
            percentage: 90,
            isCharging: false,
            isPluggedIn: true,
            cycleCount: 326,
            condition: "Normal",
            healthPercent: 81
        )
        #expect(laptopBattery.maximumCapacityPercent == 81)
        #expect(laptopBattery.healthPercent == 81)

        let desktopBattery = BatteryTelemetry(hasBattery: false, percentage: 100)
        #expect(desktopBattery.maximumCapacityPercent == nil)
    }

    @Test("HW-02: Bluetooth device model assigns correct system SF Symbols")
    func testBluetoothPeripheralIcons() {
        let airpods = BluetoothDeviceTelemetry(name: "Bat's AirPods Pro", batteryPercent: 92)
        #expect(airpods.icon == "headphones")

        let mouse = BluetoothDeviceTelemetry(name: "MX Master 3 Mouse", batteryPercent: 65)
        #expect(mouse.icon == "mouse.fill")

        let keyboard = BluetoothDeviceTelemetry(name: "Keychron K2 Keyboard", batteryPercent: 80)
        #expect(keyboard.icon == "keyboard.fill")

        let trackpad = BluetoothDeviceTelemetry(name: "Magic Trackpad", batteryPercent: 88)
        #expect(trackpad.icon == "hand.draw.fill")
    }

    @Test("HW-03: CPU telemetry collects core count and top hogs accurately")
    func testCPUTelemetry() {
        let service = HardwareTelemetryService()
        let cpu = service.readCPUTelemetry(topLimit: 5)

        #expect(cpu.coreCount > 0)
        #expect(cpu.totalUsagePercent >= 0.0 && cpu.totalUsagePercent <= 100.0)
        #expect(cpu.idlePercent >= 0.0 && cpu.idlePercent <= 100.0)

        // On a running Mac, top hogs must be discovered
        #expect(!cpu.topHogs.isEmpty)
        for hog in cpu.topHogs {
            #expect(hog.pid > 0)
            #expect(!hog.name.isEmpty)
            #expect(hog.cpuPercent >= 0.0)
            #expect(hog.memoryBytes >= 0)
        }
    }

    @Test("HW-04: Memory telemetry measures physical RAM and memory pressure level")
    func testMemoryTelemetry() {
        let service = HardwareTelemetryService()
        let mem = service.readMemoryTelemetry()

        #expect(mem.totalBytes > 0)
        #expect(mem.usedBytes > 0)
        #expect(mem.usedPercent > 0.0 && mem.usedPercent <= 100.0)
        #expect(mem.pressureLevel == .normal || mem.pressureLevel == .warning || mem.pressureLevel == .critical)
    }

    @Test("HW-05: Process output parser correctly distinguishes active and zombie processes")
    func testProcessOutputParsing() {
        let service = HardwareTelemetryService()
        let sampleOutput = """
         1234     1 R     45.2  2.1  250000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
         5678  1234 Z      0.0  0.0       0 (defunct_worker)
          888     1 S      8.5  1.2  120000 WindowServer
        """

        let (hogs, zombies) = service.parseProcessOutput(sampleOutput, topLimit: 5)

        #expect(hogs.count == 2)
        #expect(hogs[0].pid == 1234)
        #expect(hogs[0].name == "Google Chrome")
        #expect(hogs[0].cpuPercent == 45.2)
        #expect(hogs[0].isZombie == false)

        #expect(zombies.count == 1)
        #expect(zombies[0].pid == 5678)
        #expect(zombies[0].isZombie == true)
    }

    @Test("HW-06: Process sampling caching avoids redundant process execution and invalidates cleanly")
    func testProcessSamplingCache() {
        let service = HardwareTelemetryService()
        service.invalidateProcessCache()

        let (hogs1, _) = service.sampleProcesses(topLimit: 3)
        let (hogs2, _) = service.sampleProcesses(topLimit: 3)

        // Within 1.5s TTL, cached sample is returned immediately
        #expect(hogs1.map(\.pid) == hogs2.map(\.pid))

        // Invalidate cache
        service.invalidateProcessCache()
        let (hogs3, _) = service.sampleProcesses(topLimit: 3)
        #expect(!hogs3.isEmpty)
    }

    @Test("HW-07: Safe process filter isolates user apps and excludes system daemons")
    func testSafeProcessFilterExcludesSystemDaemons() {
        // The PIDs below sit above macOS's PID_MAX (99999), so they never name a real process on the machine running the
        // tests; `isSafeToKillProcess` then judges the command alone instead of whatever really owns the PID.
        // Disallow PID <= 1
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 0, command: "kernel_task"))
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 1, command: "/sbin/launchd"))

        // Disallow critical macOS system services
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 900608, command: "WindowServer"))
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 900612, command: "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"))
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 900777, command: "com.apple.AppleUserHIDDrivers"))
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 900888, command: "Dock"))
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 900999, command: "ControlCenter"))
        #expect(!HardwareTelemetryService.isSafeToKillProcess(pid: 901111, command: "Zenith"))

        // Allow user applications & developer tools
        #expect(HardwareTelemetryService.isSafeToKillProcess(pid: 901234, command: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"))
        #expect(HardwareTelemetryService.isSafeToKillProcess(pid: 902345, command: "/Applications/Slack.app/Contents/MacOS/Slack"))
        #expect(HardwareTelemetryService.isSafeToKillProcess(pid: 903456, command: "/Users/user/.nvm/versions/node/v20/bin/node"))
        #expect(HardwareTelemetryService.isSafeToKillProcess(pid: 904567, command: "node"))
        #expect(HardwareTelemetryService.isSafeToKillProcess(pid: 905678, command: "python3"))

        // parseProcessOutput with filterSafeOnly=true
        let sample = """
        900100     1 S      50.0  1.0   50000 WindowServer
        900200     1 S      40.0  2.0  100000 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
        900300     1 S      30.0  3.0  150000 /sbin/launchd
        900400     1 S      20.0  4.0  200000 /Applications/Slack.app/Contents/MacOS/Slack
        """
        let (safeHogs, _) = HardwareTelemetryService().parseProcessOutput(sample, topLimit: 5, filterSafeOnly: true)
        #expect(safeHogs.count == 2)
        #expect(safeHogs.contains { $0.pid == 900200 })
        #expect(safeHogs.contains { $0.pid == 900400 })
        #expect(!safeHogs.contains { $0.pid == 900100 })
        #expect(!safeHogs.contains { $0.pid == 900300 })
    }

    @Test("HW-06: The CPU counters may start again from 0, and samples from several threads do not collide")
    func testCPUCounterWrapAround() async {
        #expect(HardwareTelemetryService.elapsedTicks(from: 100, to: 350) == 250)
        #expect(HardwareTelemetryService.elapsedTicks(from: .max - 9, to: 20) == 30)

        let service = HardwareTelemetryService()
        await withTaskGroup(of: Double.self) { group in
            for _ in 0..<8 {
                group.addTask { (0..<200).map { _ in service.sampleCPULoad().total }.max() ?? 0 }
            }
            for await highest in group { #expect((0...100).contains(highest)) }
        }
    }

    @Test("HW-05b: Zenith's own child processes (the ps that takes the sample) are not listed")
    func testOwnChildrenAreLeftOut() {
        let sample = """
         4000     1 S     30.0  1.0  100000 Google Chrome
         4100  2000 R      7.4  0.0    3100 (ps)
         4200  2000 S      1.0  0.1   20000 perl
         4300  2000 Z      0.0  0.0       0 (sh)
        """
        let (hogs, zombies) = HardwareTelemetryService().parseProcessOutput(sample, topLimit: 5, ownPID: 2000)
        #expect(hogs.map(\.pid) == [4000])
        #expect(zombies.map(\.pid) == [4300], "a zombie child is still reported, so Boost can ask Zenith to reap it")
    }
}
