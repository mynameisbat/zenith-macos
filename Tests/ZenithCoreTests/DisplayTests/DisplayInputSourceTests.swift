import Testing
import Foundation
@testable import ZenithCore
import ZenithTestSupport

private let inputMonitor = DisplayDescriptor(id: 2, name: "Desk Monitor", isBuiltIn: false, vendor: 0x0443, model: 0x1234, serial: 7)

/// A capabilities string shaped like a real monitor's (made up): nested lists before and after 0x60.
private let sampleCapabilities =
    "(prot(monitor)type(LCD)model(Desk27)cmds(01 02 03 0C E3 F3)vcp(02 04 05 08 10 12 14(05 08 0B) 16 18 1A 52 "
    + "60( 11 12 0F) 62 AC AE B6 C6 C8 D6(01 04 05) DF FD)mswhql(1)asset_eep(40)mccs_ver(2.1))"

/// Switching a monitor's input over DDC (VCP 0x60): the packets, reading the capabilities string, and what the service
/// does, all against a simulated monitor. Nothing here talks to a real display.
@Suite("Display Input Suite")
@MainActor
struct DisplayInputSourceTests {
    private func makeService(bus: SimulatedDDCMonitor) -> DisplayBrightnessService {
        DisplayBrightnessService(
            inventory: SimulatedDisplayInventory(
                displays: [inputMonitor], links: [2: DDCLink(transport: bus, initialChip: DDCChip.standard, edid: nil)]
            ),
            native: SimulatedDisplayServices(), dimmer: GammaDimmer(control: SimulatedGamma()), timing: .instant,
            writeInterval: 0, preferences: DisplayPreferences(defaults: nil), syncInterval: 0
        )
    }

    private func bus(input: UInt16? = 0x0F, capabilities: String? = sampleCapabilities) -> SimulatedDDCMonitor {
        var features: [UInt8: SimulatedDDCMonitor.Feature] = [
            VCPCode.brightness: .init(current: 70, maximum: 100), VCPCode.volume: .init(current: 30, maximum: 100)
        ]
        if let input { features[VCPCode.inputSource] = .init(current: input, maximum: 3) }
        return SimulatedDDCMonitor(acceptedChip: DDCChip.standard, features: features, capabilities: capabilities)
    }

    // MARK: Model

    @Test("INP-01: Inputs have their MCCS names, and an unknown value still reads as something")
    func testNames() {
        #expect(DisplayInputSource.name(for: 0x0F) == "DisplayPort 1")
        #expect(DisplayInputSource.name(for: 0x12) == "HDMI 2")
        #expect(DisplayInputSource.name(for: 0x1B) == "USB-C")
        #expect(DisplayInputSource.name(for: 0x31) == "Input 0x31")
    }

    @Test("INP-02: The current input comes from the low byte, else the high one; 0 is none")
    func testCurrentFromVCP() {
        #expect(DisplayInputSource.current(fromVCP: 0x0011) == 0x11)
        #expect(DisplayInputSource.current(fromVCP: 0x0F00) == 0x0F)
        #expect(DisplayInputSource.current(fromVCP: 0x0112) == 0x12)
        #expect(DisplayInputSource.current(fromVCP: 0) == nil)
    }

    @Test("INP-03: The 0x60 list is read from the capabilities string, with or without spaces, in either case")
    func testParseCapabilities() {
        #expect(DisplayInputSource.parseCapabilities(sampleCapabilities) == [0x11, 0x12, 0x0F])
        #expect(DisplayInputSource.parseCapabilities("(vcp(10 12 60(0f1112)62))") == [0x0F, 0x11, 0x12])
        #expect(DisplayInputSource.parseCapabilities("(VCP(60 (1B 0F 0F 00) 10))") == [0x1B, 0x0F])
        // A 60 inside another feature's list is a value, not the feature.
        #expect(DisplayInputSource.parseCapabilities("(vcp(14(60 61) 10))") == nil)
        // 0x60 with no list, no vcp section, or not text at all.
        #expect(DisplayInputSource.parseCapabilities("(vcp(10 12 60 62))") == nil)
        #expect(DisplayInputSource.parseCapabilities("(prot(monitor)cmds(01 60(11)))") == nil)
        #expect(DisplayInputSource.parseCapabilities("") == nil)
    }

    @Test("INP-04: The menu is the monitor's own list or the common one, always with the current input")
    func testMenu() {
        #expect(DisplayInputSource.menu(listed: [0x11, 0x12], current: 0x11) == [0x11, 0x12])
        #expect(DisplayInputSource.menu(listed: [0x11, 0x12], current: 0x0F) == [0x0F, 0x11, 0x12])
        #expect(DisplayInputSource.menu(listed: nil, current: 0x0F) == DisplayInputSource.common)
        #expect(DisplayInputSource.menu(listed: nil, current: 0x31).first == 0x31)
    }

    // MARK: Packets and the device

    @Test("INP-05: A capabilities request carries its offset and checksum; a reply is checked and split into offset and text")
    func testCapabilitiesPackets() {
        let request = DDCPacket.capabilitiesRequest(offset: 0x0120)
        let body: [UInt8] = [0x83, 0xF3, 0x01, 0x20]
        let checksum = body.reduce(UInt8(0x6E ^ 0x51)) { $0 ^ $1 }
        #expect(request == body + [checksum])

        var reply: [UInt8] = [0x6E, 0x80 | 5, 0xE3, 0x00, 0x20, 0x28, 0x76]
        reply.append(reply.reduce(UInt8(0x50)) { $0 ^ $1 })
        let decoded = DDCPacket.decodeCapabilitiesReply(reply + [0, 0, 0])
        #expect(decoded?.offset == 0x20 && decoded?.data == [0x28, 0x76])

        var broken = reply
        broken[broken.count - 1] ^= 0xFF
        #expect(DDCPacket.decodeCapabilitiesReply(broken) == nil)
        #expect(DDCPacket.decodeCapabilitiesReply([0x6E, 0x80, 0xBE, 0, 0, 0]) == nil)
    }

    @Test("INP-06: The device reads the whole capabilities string in 32-byte fragments")
    func testReadCapabilities() {
        let monitor = bus()
        let device = DDCDevice(transport: monitor, initialChip: DDCChip.standard, timing: .instant)
        #expect(device.readCapabilities() == sampleCapabilities)
        // One request per fragment plus the empty one that ends it.
        let requests = monitor.writes.filter { $0.bytes.first == 0x83 }
        let length = sampleCapabilities.utf8.count
        let fragments = (length + 31) / 32
        #expect(requests.count == fragments + 1)
    }

    @Test("INP-07: A monitor without capabilities, or with broken replies, gives nil after its attempts")
    func testReadCapabilitiesFails() {
        let none = DDCDevice(transport: bus(capabilities: nil), initialChip: DDCChip.standard, timing: .instant)
        #expect(none.readCapabilities() == nil)
        let broken = bus()
        broken.setBehavior(.badChecksum)
        #expect(DDCDevice(transport: broken, initialChip: DDCChip.standard, timing: .instant).readCapabilities() == nil)
    }

    // MARK: The service

    @Test("INP-08: The probe reads the input, then the inputs the monitor lists")
    func testProbeReadsInput() async {
        let service = makeService(bus: bus())
        service.refresh()
        await service.waitUntilIdle()
        let display = service.displays.first
        #expect(display?.backend == .ddc)
        #expect(display?.inputSource == 0x0F)
        #expect(display?.inputSources == [0x11, 0x12, 0x0F])
        #expect(display?.inputMenu == [0x11, 0x12, 0x0F])
    }

    @Test("INP-09: A monitor that does not answer 0x60 has no input; one without capabilities gets the common menu")
    func testWithoutInputOrCapabilities() async {
        let silent = makeService(bus: bus(input: nil))
        silent.refresh()
        await silent.waitUntilIdle()
        #expect(silent.displays.first?.backend == .ddc && silent.displays.first?.inputSource == nil)

        let unlisted = makeService(bus: bus(capabilities: nil))
        unlisted.refresh()
        await unlisted.waitUntilIdle()
        #expect(unlisted.displays.first?.inputSource == 0x0F)
        #expect(unlisted.displays.first?.inputSources == nil)
        #expect(unlisted.displays.first?.inputMenu == DisplayInputSource.common)
    }

    @Test("INP-10: Choosing an input sends Set VCP 0x60 once per choice and shows it; the same input sends nothing")
    func testSelectInput() async {
        let monitor = bus()
        let service = makeService(bus: monitor)
        service.refresh()
        await service.waitUntilIdle()

        service.selectInput(0x0F, for: 2)
        await service.waitUntilIdle()
        #expect(monitor.setCommands.filter { $0.code == VCPCode.inputSource }.isEmpty)

        service.selectInput(0x11, for: 2)
        #expect(service.displays.first?.inputSource == 0x11)
        await service.waitUntilIdle()
        #expect(monitor.feature(VCPCode.inputSource)?.current == 0x11)
        #expect(monitor.setCommands.contains { $0.code == VCPCode.inputSource && $0.value == 0x11 })
    }

    @Test("INP-11: The capabilities are read once per display per launch, not on every refresh")
    func testCapabilitiesRemembered() async {
        let monitor = bus()
        let service = makeService(bus: monitor)
        service.refresh()
        await service.waitUntilIdle()
        let requestsAfterFirst = monitor.writes.filter { $0.bytes.first == 0x83 }.count
        service.refresh()
        await service.waitUntilIdle()
        #expect(monitor.writes.filter { $0.bytes.first == 0x83 }.count == requestsAfterFirst)
        #expect(service.displays.first?.inputSources == [0x11, 0x12, 0x0F])
    }

    @Test("INP-12: A display without DDC, or whose input is unknown, ignores a choice")
    func testSelectIgnored() async {
        let monitor = bus(input: nil)
        let service = makeService(bus: monitor)
        service.refresh()
        await service.waitUntilIdle()
        service.selectInput(0x11, for: 2)
        service.selectInput(0x11, for: 99)
        await service.waitUntilIdle()
        #expect(monitor.setCommands.filter { $0.code == VCPCode.inputSource }.isEmpty)
    }
}
