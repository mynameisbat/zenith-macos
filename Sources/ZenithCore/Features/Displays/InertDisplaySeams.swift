// Display seams that do nothing, for a `DisplayBrightnessService` that only shows made-up displays (the screenshot
// renderer). The ones tests drive and inspect are the Simulated ones in ZenithTestSupport.

struct InertDisplayInventory: DisplayInventory {
    @MainActor func onlineDisplays() -> [DisplayDescriptor] { [] }
    func ddcLinks(for displays: [DisplayDescriptor]) -> [UInt32: DDCLink] { [:] }
}

struct InertDisplayServices: DisplayServicesControlling {
    func canChangeBrightness(of display: UInt32) -> Bool { false }
    func brightness(of display: UInt32) -> Double? { nil }
    func setBrightness(_ value: Double, of display: UInt32) -> Bool { false }
}

struct InertGamma: GammaControlling {
    func table(for display: UInt32) -> GammaTable? { nil }
    func apply(_ table: GammaTable, to display: UInt32) -> Bool { false }
}
