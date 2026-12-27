/// How a display's brightness is changed.
public enum DisplayBackend: String, Sendable, Equatable {
    /// DDC/CI over the display's cable: the monitor's own backlight.
    case ddc
    /// DisplayServices: the built-in display and Apple displays.
    case appleNative
    /// Software: the picture's gamma table is scaled down. The backlight stays as it is.
    case gamma
    /// Nothing works on this display.
    case none
}

/// Which backend a display gets, from what it turned out to support: its own brightness control first, then DDC, then
/// software dimming.
public enum DisplayBackendPolicy {
    public static func choose(nativeCanChange: Bool, ddcBrightnessReadable: Bool, gammaAvailable: Bool) -> DisplayBackend {
        if nativeCanChange { return .appleNative }
        if ddcBrightnessReadable { return .ddc }
        return gammaAvailable ? .gamma : .none
    }
}

/// One display as the Displays page shows it.
public struct ControlledDisplay: Identifiable, Equatable, Sendable {
    /// The `CGDirectDisplayID`.
    public let id: UInt32
    public var name: String
    public var isBuiltIn: Bool
    public var backend: DisplayBackend
    /// Still finding out what the display supports (a DDC read takes a moment).
    public var isProbing: Bool
    /// 0...1.
    public var brightness: Double
    /// 0...1 when the display takes volume over DDC, else `nil`.
    public var volume: Double?
    /// The input the monitor shows (VCP 0x60, `DisplayInputSource`) when it answers that over DDC, else `nil`.
    public var inputSource: UInt8?
    /// The inputs the monitor lists in its capabilities; `nil` until they are read, or when it lists none (a menu
    /// then offers `DisplayInputSource.common`).
    public var inputSources: [UInt8]?

    /// What an input menu offers for this display: its own list or the common one, always with the current input.
    public var inputMenu: [UInt8] { DisplayInputSource.menu(listed: inputSources, current: inputSource) }

    public init(
        id: UInt32, name: String, isBuiltIn: Bool, backend: DisplayBackend, isProbing: Bool = false, brightness: Double = 1,
        volume: Double? = nil, inputSource: UInt8? = nil, inputSources: [UInt8]? = nil
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.backend = backend
        self.isProbing = isProbing
        self.brightness = brightness
        self.volume = volume
        self.inputSource = inputSource
        self.inputSources = inputSources
    }
}
