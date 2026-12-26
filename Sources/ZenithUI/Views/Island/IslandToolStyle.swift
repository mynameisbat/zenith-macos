import SwiftUI
import ZenithCore

/// How a tool looks and what a click on it does, shared by the dock and the Tools page.
@MainActor
enum IslandToolStyle {
    static func tint(for tool: IslandTool) -> Color {
        switch tool {
        case .area: return ZenithTint.capture
        case .screen: return ZenithTint.screen
        case .record: return ZenithTint.recording
        case .ocr: return ZenithTint.ocr
        case .clipboard: return ZenithTint.clipboard
        case .cleaning: return ZenithTint.general
        case .privacyShield: return ZenithTint.privacy
        case .keepAwake: return ZenithTint.keepAwake
        case .clean: return ZenithTint.cleaner
        case .uninstall: return Color(nsColor: .systemPink)
        case .cleanPhotos: return .blue
        case .cleaner: return Color(nsColor: .systemMint)
        case .boost: return Color(nsColor: .systemYellow)
        case .system: return Color(nsColor: .systemGray)
        case .ports: return ZenithTint.network
        case .homebrew: return HomebrewSettingsTab.tint
        case .displays: return Color(nsColor: .systemOrange)
        case .settings, .quit, .allTools: return Color(white: 0.24)
        }
    }

    /// The glyph colour of the tinted style: the tool's colour, and for the tools that have none (Settings, Quit, All
    /// Tools: their solid tile is dark grey) a light grey.
    static func glyphTint(for tool: IslandTool) -> Color {
        switch tool {
        case .settings, .quit, .allTools: return Color(white: 0.92)
        default: return tint(for: tool)
        }
    }

    /// The tool's name and, where it has a shortcut that is on, the shortcut: what the dock shows for the button
    /// under the pointer.
    static func caption(for tool: IslandTool) -> String {
        guard let shortcut = shortcut(for: tool) else { return tool.title }
        return "\(tool.title)  \(shortcut)"
    }

    /// Whether a switch is on; `nil` for a tool that is not a switch. It reads only the tool's own switch, so a view
    /// that asks is redrawn for that one alone.
    static func isOn(_ tool: IslandTool) -> Bool? {
        switch tool {
        case .privacyShield: return PrivacyShieldController.shared.isRunning
        case .keepAwake: return KeepAwakeService.shared.isActive
        default: return nil
        }
    }

    static func tooltip(for tool: IslandTool) -> String {
        guard let shortcut = shortcut(for: tool) else { return tool.detail }
        return "\(tool.detail) (\(shortcut))"
    }

    static func shortcut(for tool: IslandTool) -> String? {
        if tool.opensCommandPalette {
            return SettingsStore.shared.effectiveHotkey(for: HotKeyDefinition.commandPaletteId)?.menuStyleKeyEquivalent
                ?? HotKeyDefinition.defaultCommandPalette.menuStyleKeyEquivalent
        }
        guard let action = tool.hubAction else { return nil }
        // Cleaning Mode's shortcut is off unless Settings turns it on.
        if action == .cleaning, !CleaningModeSettings.shared.hotKeyEnabled { return nil }
        return SettingsStore.shared.effectiveHotkey(for: action.hotKeyId)?.menuStyleKeyEquivalent
            ?? HotKeyDefinition.menuStyle(action.shortcut)
    }

    /// A page (System, Displays) opens inside the island and a switch flips in place. Anything else closes the
    /// island first: a capture must not start with the open island in the picture, and the tools that open
    /// Zenith's Settings window (Cleaner, Ports, Homebrew, Uninstall, Settings) would otherwise leave the island
    /// open over it.
    static func activate(_ tool: IslandTool, islandState: ZenithIslandState) {
        if tool == .keepAwake {
            // On: turn it off. Off: ask for how long, right there, instead of silently meaning "until turned off".
            if KeepAwakeService.shared.isActive {
                KeepAwakeService.shared.stop()
            } else {
                IslandKeepAwakePrompt.shared.isShowing = true
            }
            return
        }
        if tool.opensCommandPalette {
            islandState.close()
            CommandPaletteController.shared.show()
            return
        }
        if tool.page == nil && !tool.isToggle { islandState.close() }
        ZenithToolActions.run(tool)
    }
}
