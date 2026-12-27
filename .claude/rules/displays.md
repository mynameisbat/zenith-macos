---
paths:
  - "Sources/ZenithCore/Features/Displays/**"
  - "Sources/ZenithDisplayPrivate/**"
  - "Sources/ZenithTestSupport/SimulatedDDCMonitor.swift"
  - "Sources/ZenithUI/Controllers/{DisplayInputSwitcher,WhiteBalanceMatchController}.swift"
  - "Sources/ZenithUI/Views/Settings/{DisplaysSettingsTab,WhiteBalanceMatchView}.swift"
  - "Sources/ZenithUI/Views/Island/IslandDisplaysPage.swift"
  - "Tests/ZenithCoreTests/DisplayTests/**"
  - "Tests/ZenithIntegrationTests/DisplayTests/**"
---

# External displays

- **Remembered display settings**: `DisplayPreferences` (Core, `UserDefaults` keys `zenith_display_gamma_brightness`, `zenith_virtual_display_enabled`, `zenith_virtual_display_resolution`, `zenith_virtual_display_target`) keeps only what nothing else keeps: software (gamma) dimming per physical display (`DisplayDescriptor.key`, vendor:model:serial, so it survives a reconnect under a new `CGDirectDisplayID`; full brightness or `restoreGamma()` forgets it) and whether the virtual display was on and at which resolution (`stop()` forgets "on", quitting does not). DDC and DisplayServices values live in the hardware and are not saved. At launch `AppComposition` calls `DisplayBrightnessService.restoreSavedDimming()` (probes the displays only if something was dimmed, otherwise nothing talks to a monitor until the Displays page opens) and `VirtualDisplayService.restoreAtLaunch()`. Tests pass their own `DisplayPreferences(defaults: nil)`; `.shared` writes the real defaults.
- **Following the built-in display**: `DisplayBrightnessService.followsBuiltInDisplay` (off by default, `DisplayPreferences.brightnessSyncEnabled`, the "Follow Built-in Display" switch on an external display in Settings → Displays) reads the built-in display's brightness through DisplayServices about once a second (every 3 s after 10 still readings; the only polling in the display code) and sets every external display (DDC or gamma) through its own `BrightnessSyncCurve` (Core: a straight line until taught; a manual change while following becomes a point, nearby or contradicting points give way; saved per `DisplayDescriptor.key` in `zenith_display_sync_curves`; Reset forgets it). Moving the built-in display from Zenith moves the others at once and teaches nothing. Without a built-in display (lid closed) nothing is changed, on purpose (MonitorControl's sync sent monitors to full brightness then). The learning idea is Lunar's Sync Mode (MIT); the code is Zenith's. Tests pass `syncInterval: 0` and drive `syncTick()`.

## Input over DDC
- **Monitor input over DDC**: `DisplayBrightnessService` reads VCP 0x60 (`VCPCode.inputSource`) in the probe, after brightness and volume, only from a monitor that answered brightness; `DisplayInputSource.current(fromVCP:)` takes the low byte, else the high one.
- A monitor with an input then has its capabilities string read (`DDCDevice.readCapabilities`, 32-byte fragments, about a second on a real monitor, on the display's queue after the page already shows) and `DisplayInputSource.parseCapabilities` takes the `60(…)` list; remembered per `DisplayDescriptor.key` for the launch (`inputListMemory`).
- `ControlledDisplay.inputMenu` is that list or `DisplayInputSource.common`, always with the current input.
- `selectInput` writes 0x60 once per choice; the UI never calls it directly but goes through `DisplayInputSwitcher.choose` (App), which confirms first (this Mac's picture leaves that monitor, and with one display there is no screen at all until the monitor's buttons switch it back): keep that confirmation.
- Settings → Displays has an Input row, the island's Displays card an input capsule (`Menu` with `.menuStyle(.button)` + `.buttonStyle(.plain)`: `.borderlessButton` drops a custom label's capsule).
- Connector names (HDMI, DisplayPort, USB-C) are not localized.
- Tests: `INP-*` with `SimulatedDDCMonitor(capabilities:)`.

## Match White
- **Match White (white balance over DDC)**: `DisplayWhiteBalance.swift` (Core: `WhiteBalanceGains`, `DisplayColorPreset` for VCP 0x14, `WhiteBalanceAdjustment`, which maps a temperature and a tint axis (-1…1) onto the three gains, and `WhiteBalanceSearch`, which halves each axis on the user's answers, `stepsPerStage` = 5) and `DisplayWhiteBalanceSession.swift` (one session: reads 0x14, 0x16/0x18/0x1A and the capabilities' `14(…)` list; asks for the User mode before any question; the first change ever saves the original per `DisplayDescriptor.key` in `zenith_display_white_balance_originals`).
- **Many monitors keep their gains per preset**, and the User mode's may be the user's own calibration: `switchToUserMode` waits until the monitor is there and reads them again (two readings that agree) before anything is asked or written, and `WhiteBalanceState.gainsPreset` says which mode saved gains belong to. If the monitor does not answer them it goes back to its preset and nothing is written over them.
- **Never save or write back a factory preset's gains**: given a gain in one, most monitors go to their User mode by themselves and keep it there, over the user's own. So the saved original holds only the preset until Zenith has been in the User mode (`saveOriginal` adds the gains then, maybe in a later session).
- Cancel and Restore Original enter the User mode, write the gains, read them back (a monitor still changing its mode drops what it is sent) and then write the preset, each step after the last (`PacedVCPWriter.submit` keeps only the latest value of a feature); `isBusy` holds the controls meanwhile.
- App: `WhiteBalanceMatchController` (a flat sRGB patch window on every screen at `.screenSaver`, the panel one level above on the built-in display) and `WhiteBalanceMatchView`; the row is in Settings → Displays, only for a DDC monitor while a built-in display exists.
- **Writes go through `PacedVCPWriter`, 0.35 s apart**: the LG it was tried on dropped a Set VCP that came under about 0.3 s after the previous one while the bus reported success (the brightness slider's 10 ms between repeats of one command is fine).
- Nothing measures light (no sensor; screenshots are identical on every display; phone photos are skewed by the camera's own white balance and by the XDR panel's narrow red phosphor), so do not add "match from a photo".
- On that LG the match was 50/50/50 → about 37/33/63, far more than small nudges, hence the search.
- Tests: `WB-*`, `SimulatedDDCMonitor` with gain and preset features (`gainsByPreset`, `presetLag` for a slow one, `gainsMoveToPreset` for one that goes to its User mode by itself); `--render-screenshots` writes `display-white-balance-*`.

## Virtual display
- **Virtual display (HiDPI)**: `VirtualDisplayService` makes a `CGVirtualDisplay` and then has the chosen external display mirror it (`DisplayMirroring`: `CGConfigureDisplayMirrorOfDisplay(config, external, virtual)` in a `.forSession` configuration; the external display is the mirror, the virtual one the master).
- A virtual display on its own was an invisible extra screen that did nothing for the monitor, so: it is never made without an external display (`targetDisplay()`: the remembered `DisplayDescriptor.key`, else the only external one); `handleDisplaysChanged` (on `didChangeScreenParametersNotification`, only for `.shared`) removes it when that display leaves (`isWaitingForDisplay`) and makes it again when it returns; and when mirroring has not taken after `mirrorAttempts` tries (the new display comes online a moment late) it is removed **and the setting turned off**, because removing it is itself a display change and retrying on that would loop.
- It identifies itself with `VirtualDisplayIdentity` (vendor 0x3456, product 0x1234), and `SystemDisplayInventory.onlineDisplays` leaves it out, so it is never in the Displays picker or the brightness list.
- `SystemVirtualDisplayManager` goes through the typed Objective-C bridge `ZenithVirtualDisplayBridge` (`ZenithDisplayPrivate`; the earlier Swift calls through the Objective-C runtime never produced a display on macOS 26 and said nothing), which logs `[ZenithVirtualDisplayBridge]` and reports the failed step as `lastFailureReason`, shown in Settings after the error.
- **Never request mirroring before the virtual display is online, active and has a mode** (`SystemDisplayMirroring.isOnline`): macOS accepts mirroring onto a display the window server never made (CGError 0) and the external display goes black with no pointer; that happened on the author's Mac from `.build/debug/Zenith`, where the virtual display got an ID but never came online.
- **A virtual display only comes online for Zenith.app** (the same code from the bundle was online and mirrored at once), so `SystemVirtualDisplayManager.isSupported` is false outside an `.app` and Settings says so; test this feature with `./scripts/bundle_app.sh` and `./Zenith.app/Contents/MacOS/Zenith` (the log then shows in the terminal).
- macOS also re-applies a remembered mirroring per display identity, hence a random serial per virtual display.
- Because the mirroring is `.forSession` and the virtual display dies with the process, `repairOrphanedMirroring` (at launch and on `stop()`) puts back an external display that mirrors a display that is gone.
- Tests use a fake `DisplayMirroring` and `mirrorRetryDelay: .zero` and await `pendingMirror` (`VDS-*`); nothing here may touch the real displays in a test.
