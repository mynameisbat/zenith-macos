import AppKit

extension NSApplication.ActivationPolicy {
    /// `.accessory` (no Dock icon, not in ⌘Tab), unless the bundle's Info.plist sets `LSUIElement` to false. Zenith
    /// ships with it true; a copy with it false shows in the Dock so UI automation tools, which do not list accessory
    /// apps, can drive it.
    package static var zenith: NSApplication.ActivationPolicy {
        (Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool) == false ? .regular : .accessory
    }
}
