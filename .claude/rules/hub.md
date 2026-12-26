---
paths:
  - "Sources/ZenithApp/Views/{CommandHub,CommandPalette}/**"
  - "Sources/ZenithApp/Controllers/{ZenithCommandHubController,CommandPaletteController,MenuBarController,StatusBarController}.swift"
  - "Sources/ZenithApp/AppDelegate.swift"
  - "Sources/ZenithCore/CommandPalette/**"
  - "Sources/ZenithCore/Controllers/MenuBarController.swift"
  - "Sources/ZenithCore/Models/{HubStatus,ZenithCommandHubModel}.swift"
  - "Sources/ZenithCore/System/{ProcessGrouping,NetworkSpeedMonitor,HardwareTelemetryService}.swift"
  - "Tests/ZenithCoreTests/{MenuBarTests,CommandPaletteTests}/**"
---

# Command Hub, menu bar icon, Zenith Command

## Menu bar icon and popover
- **No menu bar icon by default**: `AppDelegate.applyMenuBarIcon` creates or removes `MenuBarController`'s status item from `IslandWidgetSettings.needsMenuBarIcon` (the `showMenuBarIcon` switch, default off, **or** the tool dock being off: without either there would be no way to the tools). The Command Hub popover therefore only exists with the icon; its view lives on as the island's System page. Settings is always the window (`SettingsWindowController.show()`). `applicationShouldHandleReopen` (Zenith opened again while running) shows the Settings window: with no icon that is the way in that always exists, so keep it working.
- The Command Hub popover closes when Zenith stops being the active app (a transient popover does not, on ⌘Tab, and then kept sampling processes every 2.5 s), and both it and the Settings window drop their SwiftUI content 30 s after closing (`scheduleRelease`, `SettingsWindowController.contentReleaseDelay`); Settings then reopens on its default tab.

## Hub layout
- **Command Hub layout** (Control Center style, `ZenithCommandHubView`, 392 pt wide, 14 pt padding, 10 pt between rows): a search capsule (no shortcut hint: the hub has no shortcut for the field, do not invent one), two toggle tiles (`HubPrivacyShieldTile`, `HubKeepAwakeTile`: filled with the feature colour and white text while on; a click does what the old switch did, Keep Awake's clock menu and context menu hold its modes), a module of 60 pt ring gauges (CPU, Memory, Free Space, Battery when there is one) with the network line, the Running Apps module (real icon, memory, thin CPU bar, CPU %, quit button shown on hover or keyboard focus only, still after a confirmation; an app and its helpers are one row, `ProcessGrouping` (Core): the process list is read with `ps … comm=` without `-c`, which gives the full executable path, the outermost `.app` in it is the owner, CPU and memory are summed and the PID is the app's own process, which is the one asked to quit; the grouping runs in `parseProcessOutput` before the busiest are picked) and a footer (Listening Ports capsule `HubPortsButton`, round Settings and Quit).
- While searching, the matching actions come first and matching ports get their own module; Clean/Boost are two capsules under the tiles only when the island has no dock.
- The pieces are in `HubComponents.swift` (`HubSurface`, `hubModule()`, `hubCapsule()`, `HubRingGauge`, `HubToggleTile`, `HubAppRow`, `HubCircleButton`); thresholds, ring/bar fractions and the tile status lines are `HubStatus` / `HubGaugeLevel` (Core, `HubStatus.swift`, tested in `HubStatusTests`).
- Modules are semantic translucent fills with a 1 pt edge, **not** `glassEffect`: the popover behind is already Liquid Glass (glass on glass reads as mud) and the island page is black.
- Rows below the search field carry their own 10 pt top padding instead of stack spacing, because the ports list and the Homebrew capsule are usually empty and would leave a gap.
- Draw capsules as `RoundedRectangle(cornerRadius: 1000, style: .circular)`: `Capsule` with a stroke leaves stray edge marks in the off-screen renders.
- `--render-screenshots` draws the hub on a flat stand-in for the popover (radius 30), since the real glass is not there off screen.

## Zenith Command
- **Zenith Command** (⌃⌥C, `HotKeyDefinition.defaultCommandPalette`; not ⌥Space, which Alfred/Raycast take, nor ⌃⌥Space, macOS's next input source): a search-first palette over every `IslandTool` but All Tools, plus Settings and Quit.
- Core: `CommandPaletteCatalog` (keywords are plain English plus unaccented Vietnamese and are not localized), `CommandPaletteSearch` (folds case, accents and đ→d; Quit is found only by a real word start of its title, "exit" or "thoat", never by one letter, so keep its keywords from starting other tools' names), `CommandPaletteModel` (recents in `zenith_command_palette_recents`), `CommandPalettePlacement`, `CommandPaletteDurationChoice`; tests `CMD-*`.
- App: `CommandPaletteController` (hides itself and gives the front back to the previous app before running a tool, so a capture never shows it; keys are left alone while an input method has marked text) and `CommandPaletteView` (`command-palette-*` renders).
- Keep Awake asks for how long, as on the island; Quit confirms.
- The footer has two small buttons: All Tools (opens the island's Tools page, where Edit Dock is; hidden when the island cannot show pages) and Settings.

## Network speed
- **Network speed**: `NetworkSpeedMonitor` (Core) reads the 64-bit per-interface counters with `sysctl(NET_RT_IFLIST2)` and counts only `en*`/`pdp_ip*` (a VPN's `utun*` repeats the bytes of `en0`). Speed is computed per interface (`NetworkSpeed.between`), so an interface that appears or resets never makes a spike or a negative. It samples only between `acquire()` and `release()` calls from a visible view (the hub row, the island Widgets card); `pin(_:)` freezes it for `--render-screenshots`.
