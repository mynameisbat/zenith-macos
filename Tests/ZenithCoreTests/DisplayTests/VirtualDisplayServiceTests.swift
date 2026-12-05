import Foundation
import Testing
@testable import ZenithCore

@Suite("Virtual Display Service Suite")
@MainActor
struct VirtualDisplayServiceTests {
    private final class MockVirtualDisplayManager: VirtualDisplayManaging, @unchecked Sendable {
        var isSupported: Bool = true
        var createdName: String?
        var createdWidth: Int?
        var createdHeight: Int?
        var createdRate: Double?
        var createdHiDPI: Bool?
        var nextDisplayID: UInt32? = 99
        var destroyCallCount: Int = 0

        func createVirtualDisplay(name: String, width: Int, height: Int, refreshRate: Double, hiDPI: Bool) -> UInt32? {
            self.createdName = name
            self.createdWidth = width
            self.createdHeight = height
            self.createdRate = refreshRate
            self.createdHiDPI = hiDPI
            return nextDisplayID
        }

        func destroyVirtualDisplay() {
            destroyCallCount += 1
        }
    }

    @Test("VDS-01: Presets define correct pixel dimensions")
    func testPresets() {
        #expect(VirtualDisplayResolution.fourK.width == 3840)
        #expect(VirtualDisplayResolution.fourK.height == 2160)

        #expect(VirtualDisplayResolution.fiveK.width == 5120)
        #expect(VirtualDisplayResolution.fiveK.height == 2880)

        #expect(VirtualDisplayResolution.twoK.width == 2560)
        #expect(VirtualDisplayResolution.twoK.height == 1440)
    }

    /// Displays that come and go.
    private final class MutableInventory: DisplayInventory, @unchecked Sendable {
        var displays: [DisplayDescriptor]
        init(_ displays: [DisplayDescriptor]) { self.displays = displays }
        @MainActor func onlineDisplays() -> [DisplayDescriptor] { displays }
        func ddcLinks(for displays: [DisplayDescriptor]) -> [UInt32: DDCLink] { [:] }
    }

    /// Records mirroring instead of changing this Mac's displays.
    private final class FakeMirroring: DisplayMirroring, @unchecked Sendable {
        var online: Set<UInt32> = []
        var refuses = false
        /// How many checks pass before a request shows (macOS applies it a moment later); nil: it never shows.
        var appliesAfterChecks: Int? = 2
        var mirrors: [UInt32: UInt32] = [:]
        var requests = 0
        var checks = 0
        var stopped: [UInt32] = []
        @MainActor func isOnline(_ display: UInt32) -> Bool { online.contains(display) }
        @MainActor func mirror(_ display: UInt32, of master: UInt32) -> Int32 {
            requests += 1
            guard !refuses else { return 1001 }
            mirrors[display] = master
            return 0
        }
        @MainActor func isMirroring(_ display: UInt32, of master: UInt32) -> Bool {
            checks += 1
            guard let after = appliesAfterChecks else { return false }
            return checks > after && mirrors[display] == master
        }
        @MainActor func master(of display: UInt32) -> UInt32 { mirrors[display] ?? 0 }
        @MainActor func stopMirroring(_ display: UInt32) {
            stopped.append(display)
            mirrors[display] = nil
        }
    }

    private static let builtIn = DisplayDescriptor(id: 1, name: "Built-in Display", isBuiltIn: true)
    private static let lg = DisplayDescriptor(id: 7, name: "LG IPS FULLHD", isBuiltIn: false, vendor: 7789, model: 23_400, serial: 1)
    private static let dell = DisplayDescriptor(id: 8, name: "DELL U2723QE", isBuiltIn: false, vendor: 4268, model: 41_234, serial: 2)

    private struct Rig {
        let manager = MockVirtualDisplayManager()
        let mirroring = FakeMirroring()
        let inventory: MutableInventory
        let preferences: DisplayPreferences
        let service: VirtualDisplayService

        @MainActor
        init(displays: [DisplayDescriptor] = [VirtualDisplayServiceTests.builtIn, VirtualDisplayServiceTests.lg],
             preferences: DisplayPreferences = DisplayPreferences(defaults: nil), attempts: Int = 6) {
            inventory = MutableInventory(displays)
            self.preferences = preferences
            mirroring.online = Set(displays.map(\.id)).union([99])
            service = VirtualDisplayService(
                manager: manager, mirroring: mirroring, inventory: inventory, preferences: preferences,
                mirrorAttempts: attempts, mirrorRetryDelay: .zero
            )
        }
    }

    @Test("VDS-02: Turning it on makes a HiDPI virtual display and the external display mirrors it")
    func testStartVirtualDisplay() async {
        let rig = Rig()
        let service = rig.service
        #expect(!service.isActive && service.displayID == 0)

        service.resolution = .fourK
        #expect(service.start())
        await service.pendingMirror?.value
        #expect(service.isActive && service.displayID == 99)
        #expect(rig.manager.createdWidth == 3840 && rig.manager.createdHeight == 2160 && rig.manager.createdHiDPI == true)
        #expect(rig.mirroring.mirrors == [7: 99], "the LG shows the virtual display, not the other way round")
        #expect(service.mirroredDisplayID == 7)
        #expect(rig.mirroring.requests == 1, "asked once, then waited for macOS to apply it")
        #expect(rig.preferences.virtualDisplayTargetKey == Self.lg.key)
    }

    @Test("VDS-03: Turning it off ends the mirroring, then removes the virtual display")
    func testStopVirtualDisplay() async {
        let rig = Rig()
        rig.service.start()
        await rig.service.pendingMirror?.value
        rig.service.stop()
        #expect(!rig.service.isActive && rig.service.displayID == 0 && rig.service.mirroredDisplayID == 0)
        #expect(rig.mirroring.stopped == [7] && rig.mirroring.mirrors.isEmpty)
        #expect(rig.manager.destroyCallCount == 1)
        #expect(!rig.preferences.virtualDisplayEnabled)
    }

    @Test("VDS-04: Toggling switches virtual display on and off")
    func testToggle() {
        let rig = Rig()
        rig.service.toggle()
        #expect(rig.service.isActive)
        rig.service.toggle()
        #expect(!rig.service.isActive)
    }

    @Test("VDS-05: Returns false when manager is unsupported")
    func testUnsupportedManager() {
        let rig = Rig()
        rig.manager.isSupported = false
        #expect(!rig.service.start())
        #expect(!rig.service.isActive && rig.service.errorMessage != nil)
    }

    @Test("VDS-06: A virtual display that was on comes back at launch, at its resolution; one turned off does not")
    func testRememberedAcrossLaunches() {
        let preferences = DisplayPreferences(defaults: nil)
        let first = Rig(preferences: preferences).service
        #expect(!first.restoreAtLaunch(), "nothing to restore the first time")
        first.resolution = .twoK
        #expect(first.start())

        let second = Rig(preferences: preferences)
        #expect(second.service.resolution == .twoK)
        #expect(second.service.restoreAtLaunch())
        #expect(second.service.isActive && second.manager.createdWidth == 2560 && second.manager.createdHeight == 1440)
        #expect(!second.service.restoreAtLaunch(), "already on")

        second.service.stop()
        let third = Rig(preferences: preferences).service
        #expect(!third.restoreAtLaunch() && !third.isActive)
        #expect(third.resolution == .twoK, "the resolution is kept while it is off")
    }

    @Test("VDS-07: A launch where the display cannot be made leaves it off but still remembered")
    func testFailedRestoreKeepsIntent() {
        let preferences = DisplayPreferences(defaults: nil)
        preferences.virtualDisplayEnabled = true
        let rig = Rig(preferences: preferences)
        rig.manager.nextDisplayID = nil
        #expect(!rig.service.restoreAtLaunch() && !rig.service.isActive)
        #expect(preferences.virtualDisplayEnabled)
    }

    @Test("VDS-08: Without an external display nothing is made: a lone virtual display would only hide windows")
    func testNeedsExternalDisplay() {
        let rig = Rig(displays: [Self.builtIn])
        #expect(!rig.service.start())
        #expect(rig.manager.createdWidth == nil && !rig.service.isActive)
        #expect(rig.service.errorMessage != nil)
    }

    @Test("VDS-09: When the mirroring never takes, the virtual display is removed and the feature turned off")
    func testMirrorFailure() async {
        let rig = Rig()
        rig.mirroring.refuses = true
        #expect(rig.service.start())
        await rig.service.pendingMirror?.value
        #expect(!rig.service.isActive && rig.manager.destroyCallCount == 1)
        #expect(!rig.preferences.virtualDisplayEnabled, "or the next display change would try again, forever")
        #expect(rig.service.errorMessage?.contains("LG IPS FULLHD") == true)
        rig.service.handleDisplaysChanged()
        #expect(!rig.service.isActive)
    }

    @Test("VDS-09b: A request macOS accepts but never applies is undone, and the display removed")
    func testMirrorNeverApplied() async {
        let rig = Rig()
        rig.mirroring.appliesAfterChecks = nil
        #expect(rig.service.start())
        await rig.service.pendingMirror?.value
        #expect(rig.mirroring.requests == 1 && rig.mirroring.stopped == [7])
        #expect(!rig.service.isActive && rig.manager.destroyCallCount == 1)
        #expect(rig.service.errorMessage?.contains("did not apply") == true)
    }

    @Test("VDS-09c: An external display left mirroring a display that is gone is put back at launch; nothing before the virtual display is there")
    func testRepairsOrphanedMirroring() async {
        let rig = Rig()
        rig.mirroring.mirrors = [7: 33]  // a virtual display from a run that ended
        rig.service.restoreAtLaunch()
        #expect(rig.mirroring.stopped == [7] && rig.mirroring.mirrors.isEmpty)

        // A virtual display the window server never brings online is never mirrored onto.
        let late = Rig()
        late.mirroring.online.remove(99)
        #expect(late.service.start())
        await late.service.pendingMirror?.value
        #expect(late.mirroring.requests == 0 && !late.service.isActive)
        #expect(late.service.errorMessage?.contains("did not come online") == true)
    }

    @Test("VDS-09d: A monitor macOS puts in a mirror set with a virtual display that is not up is given back at once")
    func testRemembersMirroringOntoDeadDisplay() async {
        let rig = Rig(attempts: 50)
        rig.mirroring.online.remove(99)
        rig.mirroring.mirrors = [7: 99]  // macOS re-applied a remembered mirroring before Zenith asked
        #expect(rig.service.start())
        await rig.service.pendingMirror?.value
        #expect(rig.mirroring.requests == 0, "nothing is asked of a display that is not up")
        #expect(rig.mirroring.stopped.contains(7) && rig.mirroring.mirrors.isEmpty, "the monitor is put back")
        #expect(rig.mirroring.checks == 0, "it stopped on the first look, not after fifty")
        #expect(!rig.service.isActive && rig.manager.destroyCallCount == 1)
    }

    @Test("VDS-10: Unplugging the display removes the virtual one; plugging it back brings it back")
    func testFollowsTheDisplay() async {
        let rig = Rig()
        rig.service.start()
        await rig.service.pendingMirror?.value

        rig.inventory.displays = [Self.builtIn]
        rig.mirroring.online.remove(7)
        rig.service.handleDisplaysChanged()
        #expect(!rig.service.isActive && rig.service.isWaitingForDisplay)
        #expect(rig.manager.destroyCallCount == 1 && rig.preferences.virtualDisplayEnabled)

        rig.service.handleDisplaysChanged()  // another change while it is gone: still waiting, nothing made
        #expect(!rig.service.isActive && rig.manager.destroyCallCount == 1)

        rig.inventory.displays = [Self.builtIn, Self.lg]
        rig.mirroring.online.insert(7)
        rig.service.handleDisplaysChanged()
        await rig.service.pendingMirror?.value
        #expect(rig.service.isActive && !rig.service.isWaitingForDisplay && rig.service.mirroredDisplayID == 7)

        rig.service.handleDisplaysChanged()  // the change mirroring itself makes: nothing new
        #expect(rig.manager.destroyCallCount == 1)
    }

    @Test("VDS-11: With two external displays it waits to be told which, and remembers the choice by display")
    func testChoosesAmongDisplays() async {
        let rig = Rig(displays: [Self.builtIn, Self.lg, Self.dell])
        #expect(rig.service.targetDisplay() == nil)
        #expect(!rig.service.start() && rig.manager.createdWidth == nil)

        rig.service.select(Self.dell)
        #expect(rig.service.targetDisplay() == Self.dell && !rig.service.isActive)
        #expect(rig.service.start())
        await rig.service.pendingMirror?.value
        #expect(rig.mirroring.mirrors == [8: 99])
    }

    @Test("VDS-12: The virtual display is never offered as a display, and the preset is twice the monitor's width")
    func testIdentityAndPresets() {
        let virtual = DisplayDescriptor(id: 99, name: VirtualDisplayService.virtualDisplayName, isBuiltIn: false,
                                        vendor: VirtualDisplayIdentity.vendorID, model: VirtualDisplayIdentity.productID)
        #expect(virtual.isZenithVirtualDisplay && !Self.lg.isZenithVirtualDisplay)
        let rig = Rig(displays: [Self.builtIn, Self.lg, virtual])
        #expect(rig.service.candidateDisplays() == [Self.lg])

        #expect(VirtualDisplayResolution.matching(pixelWidth: 1920) == .fourK)
        #expect(VirtualDisplayResolution.matching(pixelWidth: 1280) == .twoK)
        #expect(VirtualDisplayResolution.matching(pixelWidth: 2560) == .fiveK)
        #expect(VirtualDisplayResolution.matching(pixelWidth: 3840) == .fiveK)
    }
}
