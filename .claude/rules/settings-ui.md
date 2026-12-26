---
paths:
  - "Sources/ZenithApp/Views/{Settings,Common,Snippets}/**"
  - "Sources/ZenithApp/ScreenshotRenderer.swift"
  - "Sources/ZenithCore/Controllers/SettingsWindowController.swift"
  - "Sources/ZenithCore/Models/ZenithPermissionsModel.swift"
  - "Sources/ZenithCore/Services/SystemPermissions.swift"
  - "Tests/ZenithCoreTests/SettingsTests/**"
  - "Tests/ZenithCoreTests/PermissionsReportTests.swift"
---

# Settings window, permissions, snippet menu

- **Settings window and snippet menu**: the Settings window is 880 × 620 pt, fixed (`SettingsWindowController.defaultWidth/Height`); Cleaner's sub-tab bar falls back to a pop-up menu when a translation does not fit (`ViewThatFits`). The snippet menu (`SnippetPickerView`, ⌃⌥S) is a 28 pt Liquid-Glass plate with a capsule field and accent-filled rows like the clipboard strip (`drawsGlass: false` only for `--render-screenshots`, which writes `snippet-picker-*`).
- **Settings look**: `ZenithPreferencesView` is a custom sidebar (not `NavigationSplitView`: it needs coloured tiles, search and the identity row) drawn flush at 214 pt (`.regularMaterial`; `glassEffect` flattened the labels in an off-screen render, so do not use it there), 34 pt rows, a 13% accent fill when selected, with a 26 pt bold page title above the pane's content. `ZenithSettingsSection` / `ZenithSettingsRow` / `ZenithSettingsDivider` (`ZenithSettingsMetrics`: card radius 20, 30 pt icon tile, 1 pt hairlines; a divider `inset` above 12 means "row with an icon") carry the grouped look to every pane: restyle them, not the panes. `IslandSettingsPreview` is the static "Live preview" island at the top of the Dynamic Island pane (made-up track, fixed times, no timers or services; follows the timer/calendar/network/tool-dock switches and `dockIconStyle`).
- `--render-screenshots DIR` also writes the island widgets, the annotation editor and five Settings panes (General, Shortcuts, Dynamic Island, Ports, Permissions, with stand-in permission and login-item services). Cleaner and Privacy Shield are not rendered: they read the real Mac. Use it to check a UI change in both appearances.
- Screen capture needs Screen Recording permission; Accessibility is used by `AutoPasteService` and as the fallback for the hardware media keys (`MediaKeys.swift`); AppleScript control of Music/Spotify, Music artwork and asking Finder to trash protected leftovers need Automation. The Settings → Permissions page (`ZenithPermissionsModel`, `PermissionsGuideView`) reads each state without prompting and never requests anything; Automation is `askedPerApp` because macOS reports it per target app. A feature that gains an on/off switch must be mapped in `LiveFeatureActivity` (today: the calendar widget, Cleaning Mode, typed snippets and the recording microphone), or the page keeps calling it always available and cannot warn about a permission nothing uses.
