import Testing
import Foundation
@testable import ZenithCore
import ZenithTestSupport

private let deskMonitor = DisplayDescriptor(id: 2, name: "Desk Monitor", isBuiltIn: false, vendor: 0x1E6D, model: 0x5AB8, serial: 9)

/// The capabilities string of the LG monitor this feature was tried on (model MP68), as it answered.
private let lgCapabilities =
    "(prot(monitor)type(lcd)model(MP68)cmds(01 02 03 0C E3 F3)vcp(02030405080B0C101214(01 05 06 07 08 0B)1516181A4D4E4F"
    + "5260(01 03 04)626C6E70878DACAEB6C0C6C8C9D6(01 04)DFE0E1E3(00 01 02 03 04 10 11 12 13 14)ECEFFD(00 01)FE(00 01 02)"
    + "F4F5F6F7F8F9FF)mswhql(1)mccs_ver(2.1))"

@Suite("Display white balance (Match White)")
struct DisplayWhiteBalanceTests {
    private func bus(preset: UInt16? = 0x0B, gains: (UInt16, UInt16, UInt16)? = (50, 50, 50), capabilities: String? = lgCapabilities) -> SimulatedDDCMonitor {
        var features: [UInt8: SimulatedDDCMonitor.Feature] = [VCPCode.brightness: .init(current: 70, maximum: 100)]
        if let preset { features[VCPCode.colorPreset] = .init(current: preset, maximum: 11) }
        if let gains {
            features[VCPCode.redGain] = .init(current: gains.0, maximum: 100)
            features[VCPCode.greenGain] = .init(current: gains.1, maximum: 100)
            features[VCPCode.blueGain] = .init(current: gains.2, maximum: 100)
        }
        return SimulatedDDCMonitor(features: features, capabilities: capabilities)
    }

    private func link(_ bus: SimulatedDDCMonitor) -> DisplayWhiteBalanceLink {
        DisplayWhiteBalanceLink(
            displayID: deskMonitor.id, name: deskMonitor.name, key: deskMonitor.key,
            device: DDCDevice(transport: bus, initialChip: DDCChip.standard, timing: .instant),
            queue: DispatchQueue(label: "test.white-balance")
        )
    }

    @MainActor
    private func session(_ bus: SimulatedDDCMonitor, preferences: DisplayPreferences = DisplayPreferences(defaults: nil)) async -> DisplayWhiteBalanceSession {
        let session = DisplayWhiteBalanceSession(link: link(bus), preferences: preferences, writeGap: 0)
        await session.load()
        return session
    }

    private func gains(_ bus: SimulatedDDCMonitor) -> WhiteBalanceGains? {
        guard let red = bus.feature(VCPCode.redGain), let green = bus.feature(VCPCode.greenGain), let blue = bus.feature(VCPCode.blueGain) else { return nil }
        return WhiteBalanceGains(red: red.current, green: green.current, blue: blue.current)
    }

    // MARK: Presets

    @Test("WB-01: Presets have their MCCS names; the 0x14 list is read from the capabilities string")
    func testPresets() {
        #expect(DisplayColorPreset.name(for: 0x01) == "sRGB")
        #expect(DisplayColorPreset.name(for: 0x05) == "6500 K")
        #expect(DisplayColorPreset.name(for: 0x31) == "Preset 0x31")
        #expect(DisplayColorPreset.parseCapabilities(lgCapabilities) == [0x01, 0x05, 0x06, 0x07, 0x08, 0x0B])
        // The LG's 0x60 list is still read by the shared parser.
        #expect(DisplayInputSource.parseCapabilities(lgCapabilities) == [0x01, 0x03, 0x04])
        #expect(DisplayColorPreset.isUser(0x0B) && DisplayColorPreset.isUser(0x0D) && !DisplayColorPreset.isUser(0x05))
    }

    @Test("WB-02: The reference presets are 6500 K then sRGB, only those listed; the User mode is the first one listed")
    func testReferenceAndUserPresets() {
        #expect(DisplayColorPreset.referencePresets(listed: [0x01, 0x05, 0x0B]) == [0x05, 0x01])
        #expect(DisplayColorPreset.referencePresets(listed: [0x05, 0x08]) == [0x05])
        #expect(DisplayColorPreset.referencePresets(listed: nil) == [0x05, 0x01])
        #expect(DisplayColorPreset.userPreset(listed: [0x05, 0x0C, 0x0B]) == 0x0C)
        #expect(DisplayColorPreset.userPreset(listed: [0x05]) == 0x0B)
        #expect(DisplayColorPreset.userPreset(listed: nil) == 0x0B)
    }

    // MARK: Adjustment

    @Test("WB-03: No adjustment keeps the gains; cooler lowers red and green and raises blue; nothing leaves 0…max")
    func testAdjustmentGains() {
        let base = WhiteBalanceGains(red: 50, green: 50, blue: 50)
        #expect(WhiteBalanceAdjustment().gains(from: base, maximum: 100) == base)
        let cooler = WhiteBalanceAdjustment(temperature: 0.5).gains(from: base, maximum: 100)
        #expect(cooler.red < 50 && cooler.green < 50 && cooler.blue > 50)
        let warmer = WhiteBalanceAdjustment(temperature: -0.5).gains(from: base, maximum: 100)
        #expect(warmer.red == 50 && warmer.green == 50 && warmer.blue < 50)
        let pinker = WhiteBalanceAdjustment(tint: 0.5).gains(from: base, maximum: 100)
        #expect(pinker.green < 50 && pinker.red == 50 && pinker.blue == 50)
        let extreme = WhiteBalanceAdjustment(temperature: 1, tint: 1).gains(from: WhiteBalanceGains(red: 10, green: 10, blue: 95), maximum: 100)
        #expect(extreme.red == 0 && extreme.green == 0 && extreme.blue == 100)
        // A monitor whose gains go to 255 moves by the same share.
        let wide = WhiteBalanceAdjustment(temperature: 1).gains(from: WhiteBalanceGains(red: 128, green: 128, blue: 128), maximum: 255)
        #expect(wide.red == 64 && wide.blue == 205)
    }

    @Test("WB-04: Around the LG's match: halfway cooler and a little pinker is close to the 37/33/63 found by eye")
    func testAdjustmentNearMatch() {
        let gains = WhiteBalanceAdjustment(temperature: 0.5, tint: 0.4).gains(from: WhiteBalanceGains(red: 50, green: 50, blue: 50), maximum: 100)
        #expect(abs(Int(gains.red) - 37) <= 2 && abs(Int(gains.green) - 33) <= 2 && abs(Int(gains.blue) - 63) <= 2)
    }

    // MARK: Search

    @Test("WB-05: Each answer halves the range in the right direction")
    func testSearchHalves() {
        var search = WhiteBalanceSearch()
        #expect(search.stage == .temperature && search.adjustment.temperature == 0)
        search.answer(.warmer)
        #expect(search.adjustment.temperature == 0.5)
        search.answer(.cooler)
        #expect(search.adjustment.temperature == 0.25)
        search.answer(.warmer)
        #expect(search.adjustment.temperature == 0.375)
        // Answers of the other stage are ignored.
        search.answer(.pinker)
        #expect(search.adjustment.temperature == 0.375 && search.answeredInStage == 3)
    }

    @Test("WB-06: Same moves on to tint and then ends; a stage ends by itself after its fifth answer")
    func testSearchStages() {
        var search = WhiteBalanceSearch()
        search.answer(.same)
        #expect(search.stage == .tint && search.adjustment.temperature == 0)
        search.answer(.greener)
        #expect(search.adjustment.tint == 0.5)
        search.answer(.same)
        #expect(search.stage == .done)

        var long = WhiteBalanceSearch()
        for _ in 0..<WhiteBalanceSearch.stepsPerStage { long.answer(.warmer) }
        #expect(long.stage == .tint)
        #expect(long.adjustment.temperature > 0.9 && long.adjustment.temperature < 1)
    }

    @Test("WB-07: Undo takes an answer back, across a stage change too")
    func testSearchUndo() {
        var search = WhiteBalanceSearch()
        #expect(!search.canUndo)
        search.answer(.warmer)
        search.answer(.same)
        #expect(search.stage == .tint)
        search.undo()
        #expect(search.stage == .temperature && search.adjustment.temperature == 0.5 && search.answeredInStage == 1)
        search.undo()
        #expect(search == WhiteBalanceSearch())
    }

    // MARK: Session

    @Test("WB-08: A session reads the preset, the gains, their maximum and the presets listed")
    @MainActor
    func testSessionLoads() async {
        let session = await session(bus(gains: (48, 46, 50)))
        #expect(session.phase == .ready)
        #expect(session.gains == WhiteBalanceGains(red: 48, green: 46, blue: 50))
        #expect(session.maximum == 100)
        #expect(session.preset == 0x0B && session.isInUserMode)
        #expect(session.listedPresets == [0x01, 0x05, 0x06, 0x07, 0x08, 0x0B])
        #expect(session.referencePresets == [0x05, 0x01])
    }

    @Test("WB-09: A monitor without gains offers its presets only; one without either is unsupported")
    @MainActor
    func testSessionWithoutGains() async {
        #expect(await session(bus(gains: nil)).phase == .presetsOnly)
        #expect(await session(bus(preset: nil, gains: nil, capabilities: nil)).phase == .unsupported)
    }

    @Test("WB-10: An answer writes only the gains that changed, and the monitor ends up with them")
    @MainActor
    func testAnswerWrites() async {
        let monitor = bus()
        let session = await session(monitor)
        session.answer(.warmer)
        await session.finish()
        let expected = WhiteBalanceAdjustment(temperature: 0.5).gains(from: WhiteBalanceGains(red: 50, green: 50, blue: 50), maximum: 100)
        #expect(session.gains == expected)
        #expect(gains(monitor) == expected)
        #expect(Set(monitor.setCommands.map(\.code)) == [VCPCode.redGain, VCPCode.greenGain, VCPCode.blueGain])
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x0B)
    }

    @Test("WB-11: The first change saves the original values once; a later session keeps the first ones")
    @MainActor
    func testOriginalSavedOnce() async {
        let preferences = DisplayPreferences(defaults: nil)
        let monitor = bus(preset: 0x05, gains: (50, 50, 50))
        let first = await session(monitor, preferences: preferences)
        #expect(!first.hasSavedOriginal)
        first.switchToUserMode()
        await first.finish()
        first.answer(.warmer)
        await first.finish()
        #expect(first.hasSavedOriginal)
        let original = WhiteBalanceState(preset: 0x05, gains: WhiteBalanceGains(red: 50, green: 50, blue: 50), gainsPreset: 0x0B)
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key) == original)

        let second = await session(monitor, preferences: preferences)
        #expect(second.hasSavedOriginal)
        second.answer(.warmer)
        await second.finish()
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key) == original)
    }

    @Test("WB-12: Cancel puts back the gains and then the preset the session began with")
    @MainActor
    func testCancelRestores() async {
        let monitor = bus(preset: 0x05, gains: (50, 50, 50))
        let session = await session(monitor)
        session.switchToUserMode()
        await session.finish()
        session.answer(.warmer)
        session.setGain(40, for: .blue)
        await session.cancel()
        #expect(gains(monitor) == WhiteBalanceGains(red: 50, green: 50, blue: 50))
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
        // The preset is written after the gains: on a real monitor a gain moves it back to User.
        #expect(monitor.setCommands.last?.code == VCPCode.colorPreset)
    }

    @Test("WB-13: Cancel without a change writes nothing")
    @MainActor
    func testCancelWithoutChange() async {
        let monitor = bus()
        let session = await session(monitor)
        await session.cancel()
        #expect(monitor.setCommands.isEmpty)
    }

    @Test("WB-14: Restore Original puts the saved values back and forgets them")
    @MainActor
    func testRestoreOriginal() async {
        let preferences = DisplayPreferences(defaults: nil)
        let monitor = bus(preset: 0x0B, gains: (50, 50, 50))
        let session = await session(monitor, preferences: preferences)
        session.setGain(37, for: .red)
        session.applyPreset(0x05)
        await session.finish()
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)

        await DisplayWhiteBalanceSession.restoreOriginal(using: link(monitor), preferences: preferences, writeGap: 0)
        #expect(gains(monitor) == WhiteBalanceGains(red: 50, green: 50, blue: 50))
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x0B)
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key) == nil)
    }

    @Test("WB-15: Questions wait for the User mode; a gain set by hand in a preset asks for the User mode first")
    @MainActor
    func testUserModeFirst() async {
        let monitor = bus(preset: 0x05)
        let session = await session(monitor)
        #expect(!session.canAnswer)
        session.answer(.warmer)
        await session.finish()
        #expect(monitor.setCommands.isEmpty)

        session.setGain(45, for: .red)
        await session.finish()
        #expect(monitor.setCommands.first?.code == VCPCode.colorPreset && monitor.setCommands.first?.value == 0x0B)
        #expect(monitor.feature(VCPCode.redGain)?.current == 45)
        #expect(session.isInUserMode && session.isAdjustedByHand && !session.canAnswer)
        session.startOver()
        #expect(session.canAnswer)
    }

    // MARK: Monitors that keep gains per preset

    private static let factoryGains = WhiteBalanceGains(red: 50, green: 50, blue: 50)
    /// What the user (or a calibration) set in the monitor's User mode.
    private static let ownGains = WhiteBalanceGains(red: 44, green: 47, blue: 52)

    /// Keeps 50/50/50 in its factory presets and the user's own gains in its User mode. A gain written in a factory
    /// preset moves it to that mode, as it does most monitors.
    private func perPresetBus(preset: UInt16, lag: Int = 0) -> SimulatedDDCMonitor {
        SimulatedDDCMonitor(
            features: [
                VCPCode.colorPreset: .init(current: preset, maximum: 11),
                VCPCode.redGain: .init(current: 0, maximum: 100),
                VCPCode.greenGain: .init(current: 0, maximum: 100),
                VCPCode.blueGain: .init(current: 0, maximum: 100)
            ],
            capabilities: lgCapabilities,
            gainsByPreset: [0x01: Self.factoryGains, 0x05: Self.factoryGains, 0x0B: Self.ownGains],
            presetLag: lag,
            gainsMoveToPreset: 0x0B
        )
    }

    private func warmerThanOwn() -> WhiteBalanceGains {
        WhiteBalanceAdjustment(temperature: 0.5).gains(from: Self.ownGains, maximum: 100)
    }

    @Test("WB-17: The questions start from the gains the User mode has, not the preset's, and Cancel puts those back")
    @MainActor
    func testUserModeKeepsItsOwnGains() async {
        let preferences = DisplayPreferences(defaults: nil)
        let monitor = perPresetBus(preset: 0x05)
        let session = await session(monitor, preferences: preferences)
        #expect(session.gains == Self.factoryGains)

        session.switchToUserMode()
        #expect(session.isBusy && !session.canAnswer)
        session.answer(.warmer)     // too early: ignored
        await session.finish()
        #expect(!session.isBusy && session.canAnswer)
        #expect(session.gains == Self.ownGains)
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)

        session.answer(.warmer)
        await session.finish()
        #expect(monitor.gains(inPreset: 0x0B) == warmerThanOwn())
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key)
            == WhiteBalanceState(preset: 0x05, gains: Self.ownGains, gainsPreset: 0x0B))

        await session.cancel()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.gains(inPreset: 0x05) == Self.factoryGains)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
    }

    @Test("WB-18: Cancel puts the User mode's gains back even after a factory preset was picked")
    @MainActor
    func testCancelFromAFactoryPreset() async {
        let monitor = perPresetBus(preset: 0x0B)
        let session = await session(monitor)
        session.answer(.warmer)
        await session.finish()
        session.applyPreset(0x05)
        await session.finish()
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
        await session.cancel()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x0B)
    }

    @Test("WB-19: A slider moved in a factory preset changes that gain of the User mode and no other")
    @MainActor
    func testSliderInAFactoryPreset() async {
        let monitor = perPresetBus(preset: 0x05)
        let session = await session(monitor)
        // A drag: several values before the monitor has got to its User mode.
        for value in [48, 43, 40] as [UInt16] { session.setGain(value, for: .red) }
        #expect(session.gains.red == 40)
        await session.finish()
        let expected = WhiteBalanceGains(red: 40, green: 47, blue: 52)
        #expect(session.gains == expected && session.isAdjustedByHand)
        #expect(monitor.gains(inPreset: 0x0B) == expected)
        await session.cancel()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
    }

    @Test("WB-20: Restore Original in a later session reaches the User mode's gains whatever mode the monitor is in")
    @MainActor
    func testRestoreOriginalPerPreset() async {
        let preferences = DisplayPreferences(defaults: nil)
        let monitor = perPresetBus(preset: 0x05)
        let session = await session(monitor, preferences: preferences)
        session.switchToUserMode()
        await session.finish()
        session.answer(.warmer)
        await session.finish()      // Done
        // Later the user picks sRGB with the monitor's own buttons.
        DDCDevice(transport: monitor, initialChip: DDCChip.standard, timing: .instant).write(VCPCode.colorPreset, value: 0x01)
        #expect(monitor.gains(inPreset: 0x0B) == warmerThanOwn())

        await DisplayWhiteBalanceSession.restoreOriginal(using: link(monitor), preferences: preferences, writeGap: 0)
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key) == nil)
    }

    @Test("WB-21: A monitor slow to change its mode is waited for, both ways")
    @MainActor
    func testSlowModeChange() async {
        let monitor = perPresetBus(preset: 0x05, lag: 3)
        let session = await session(monitor)
        session.switchToUserMode()
        await session.finish()
        #expect(session.gains == Self.ownGains)
        session.answer(.warmer)
        await session.finish()
        #expect(monitor.gains(inPreset: 0x0B) == warmerThanOwn())

        // Cancel comes while it is still changing to sRGB. It says it is in its User mode, but drops the first gains.
        session.applyPreset(0x01)
        await session.finish()
        await session.cancel()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.setCommands.last?.code == VCPCode.colorPreset && monitor.setCommands.last?.value == 0x05)
    }

    @Test("WB-22: When the monitor does not say which gains its User mode has, nothing is written over them")
    @MainActor
    func testUnknownUserModeGains() async {
        let monitor = perPresetBus(preset: 0x05)
        let session = await session(monitor)
        session.setGain(30, for: .green)
        monitor.setBehavior(.alwaysNull)
        await session.finish()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(Set(monitor.setCommands.map(\.code)) == [VCPCode.colorPreset])
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
        #expect(session.preset == 0x05 && !session.isBusy && !session.isAdjustedByHand)
        #expect(session.gains == Self.factoryGains)
    }

    @Test("WB-23: Cancel during the change of mode puts the monitor back as it was")
    @MainActor
    func testCancelDuringTheSwitch() async {
        let monitor = perPresetBus(preset: 0x05)
        let session = await session(monitor)
        session.setGain(30, for: .green)
        await session.cancel()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
    }

    @Test("WB-25: When only presets were picked, Cancel and Restore Original put the preset back and write no gain")
    @MainActor
    func testOnlyPresetsPicked() async {
        let preferences = DisplayPreferences(defaults: nil)
        let monitor = perPresetBus(preset: 0x05)
        let cancelled = await session(monitor, preferences: preferences)
        cancelled.applyPreset(0x01)
        await cancelled.cancel()
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)

        let kept = await session(monitor, preferences: preferences)
        kept.applyPreset(0x01)
        await kept.finish()
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x01)
        await DisplayWhiteBalanceSession.restoreOriginal(using: link(monitor), preferences: preferences, writeGap: 0)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)

        #expect(Set(monitor.setCommands.map(\.code)) == [VCPCode.colorPreset])
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
    }

    @Test("WB-26: The User mode's gains join a saved original that has only the preset, before the first one is changed",
          arguments: [0x01, 0x0B] as [UInt16])
    @MainActor
    func testGainsJoinTheOriginalLater(presetOfTheLaterSession: UInt16) async {
        let preferences = DisplayPreferences(defaults: nil)
        let monitor = perPresetBus(preset: 0x05)
        let first = await session(monitor, preferences: preferences)
        first.applyPreset(0x01)
        await first.finish()
        #expect(first.hasSavedOriginal)

        // Meanwhile the user may have picked the User mode with the monitor's own buttons.
        DDCDevice(transport: monitor, initialChip: DDCChip.standard, timing: .instant)
            .write(VCPCode.colorPreset, value: presetOfTheLaterSession)
        let second = await session(monitor, preferences: preferences)
        second.switchToUserMode()
        await second.finish()
        second.answer(.warmer)
        await second.finish()
        #expect(monitor.gains(inPreset: 0x0B) == warmerThanOwn())
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key)
            == WhiteBalanceState(preset: 0x05, gains: Self.ownGains, gainsPreset: 0x0B))

        await second.restoreOriginal()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
        #expect(monitor.feature(VCPCode.colorPreset)?.current == 0x05)
    }

    @Test("WB-27: Gains an earlier version saved are not replaced: what the User mode has now may be that version's match")
    @MainActor
    func testEarlierOriginalIsKept() async throws {
        let defaults = try #require(TestDefaults.make("white-balance-\(UUID().uuidString)"))
        defaults.set([deskMonitor.key: ["preset": 0x05, "red": 50, "green": 50, "blue": 50]], forKey: DisplayPreferences.whiteBalanceOriginalsKey)
        let preferences = DisplayPreferences(defaults: defaults)
        let monitor = perPresetBus(preset: 0x05)
        let session = await session(monitor, preferences: preferences)
        session.switchToUserMode()
        await session.finish()
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: deskMonitor.key)?.gains == Self.factoryGains)
        // Cancel still puts back what this session found there.
        session.answer(.warmer)
        await session.cancel()
        #expect(monitor.gains(inPreset: 0x0B) == Self.ownGains)
    }

    @Test("WB-24: An original saved by an earlier version still loads; gains read in a User mode belong to it")
    func testOriginalFromAnEarlierVersion() throws {
        let defaults = try #require(TestDefaults.make("white-balance-\(UUID().uuidString)"))
        defaults.set([
            "user": ["preset": 0x0B, "red": 48, "green": 46, "blue": 50],
            "factory": ["preset": 0x05, "red": 50, "green": 50, "blue": 50]
        ], forKey: DisplayPreferences.whiteBalanceOriginalsKey)
        let preferences = DisplayPreferences(defaults: defaults)
        let user = try #require(preferences.whiteBalanceOriginal(forDisplayKey: "user"))
        #expect(user.gains == WhiteBalanceGains(red: 48, green: 46, blue: 50) && user.gainsPreset == 0x0B)
        #expect(preferences.whiteBalanceOriginal(forDisplayKey: "factory")?.gainsPreset == nil)
        // The mode the gains belong to is kept across launches.
        let state = WhiteBalanceState(preset: 0x05, gains: Self.ownGains, gainsPreset: 0x0C)
        preferences.setWhiteBalanceOriginal(state, forDisplayKey: "new")
        #expect(DisplayPreferences(defaults: defaults).whiteBalanceOriginal(forDisplayKey: "new") == state)
    }

    @Test("WB-16: Writes are paced and only the latest value of each feature is sent")
    @MainActor
    func testPacedWriter() async {
        let monitor = bus()
        let device = DDCDevice(transport: monitor, initialChip: DDCChip.standard, timing: .instant)
        let writer = PacedVCPWriter(device: device, queue: DispatchQueue(label: "test.paced"), gap: 0.02)
        let start = Date()
        writer.submit([(VCPCode.redGain, 40), (VCPCode.greenGain, 41)])
        writer.submit([(VCPCode.redGain, 42), (VCPCode.blueGain, 60)])
        await writer.idle()
        // Each write goes out twice (`DDCTiming.setRepeats`): count the features written, one after another.
        var writes: [String] = []
        for set in monitor.setCommands.map({ "\($0.code):\($0.value)" }) where writes.last != set { writes.append(set) }
        // The first write may already be under way when the second batch comes; whatever ran, the last values win.
        #expect(gains(monitor) == WhiteBalanceGains(red: 42, green: 41, blue: 60))
        #expect(writes.count >= 3 && writes.count <= 4)
        #expect(Date().timeIntervalSince(start) >= 0.02 * Double(writes.count) - 0.005)
    }
}
