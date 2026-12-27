# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Zenith is a macOS 27+ menu-bar utility (Swift 6.2, SwiftUI + AppKit, SwiftPM only — no Xcode project): clipboard history, screen capture/annotation, Vision OCR, a notch "Dynamic Island" (Now Playing, charging HUD, drop shelf), disk cleaner, and a DoH/anti-DPI local proxy. `docs/features.md` is the accurate feature reference; `README.md` is the short front page.

## Rules by area

Details live in `.claude/rules/`, one file per area. A rule file loads by itself when you open a file it covers. If you have not opened one that way (for example you only searched or used `cat`), read the rule file before you change that area.

| Working on | Read first |
|---|---|
| Island window, hover, swipes, pages, notices | `.claude/rules/island.md` |
| Dock, Tools page, widgets, Keep Awake on the island | `.claude/rules/island-dock.md` |
| Now Playing, media keys, the perl adapter | `.claude/rules/now-playing.md` |
| Command Hub, menu bar icon, Zenith Command, network speed | `.claude/rules/hub.md` |
| Clipboard history, privacy, the strip | `.claude/rules/clipboard.md` |
| Capture, annotation, pinned pictures | `.claude/rules/capture.md` |
| Screen recording, microphone | `.claude/rules/recording.md` |
| Brightness, DDC, white balance, virtual display | `.claude/rules/displays.md` |
| Privacy Shield, system proxy, tracker blocking | `.claude/rules/privacy-shield.md` |
| Cleaner, purge, uninstaller, slimmer | `.claude/rules/cleaner.md` |
| Clean Photos | `.claude/rules/clean-photos.md` |
| Updater, signing scripts | `.claude/rules/updater.md` |
| Settings window, permissions page, snippet menu | `.claude/rules/settings-ui.md` |
| AI agent limits, Claude Code status line | `.claude/rules/ai-agents.md` |
| Website, published screenshots | `.claude/rules/website.md` |
| Tests, CI | `.claude/rules/testing.md` |

No rule file yet, so read the code first: scrolling capture, snippets, Homebrew, ports, display resolution (`DisplayModeService`), Cleaning Mode, Getting Started.

## Commands

```bash
swift build                          # debug build; run it before `swift run`, which does not build the Now Playing adapter
swift run Zenith                     # run the menu-bar app (also: --smoke-test, --version, --help)
swift test --filter NowPlayingAndBatteryHUDTests   # one suite; a test function name also works
./scripts/test_each_suite.sh         # every suite (what CI runs), about 1-2 min; ONLY_SUITES="A B" limits it, ZENITH_STRESS=1 adds the slow stress tests
swift run Zenith --render-screenshots DIR   # PNGs of the island, Command Hub and clipboard with made-up data (website/assets/shots)
./scripts/bundle_app.sh              # release build -> Zenith.app, signed by scripts/sign_app.sh (local identity if present, else ad hoc)
./scripts/setup_signing.sh           # once per Mac: self-signed "Zenith Local Signing" identity in the login keychain
./scripts/create_dmg.sh              # release DMG
./scripts/check_localization.sh      # strings the code uses that Localization/vi.lproj does not translate (~1.5 min)
```

- Never run a plain `swift test` over all suites: it can stall. Use the script (one `--no-parallel` process, then a process per suite if that fails). `./scripts/lint.sh` checks swift-format's rules (not its layout), scripts, plists and translations; CI runs it with `--all`.
- `Info.plist` is `Config/Info.plist`; `scripts/bundle_app.sh` copies it and stamps the version. Plist keys (e.g. `NSAppleEventsUsageDescription`) are edited there. `Zenith.app` and `*.dmg` in the repo root are gitignored build outputs.
- **The deployment target is macOS 27.0**. Keep `.macOS("27.0")` in Package.swift (tools 6.2), the bundle plist and both Mach-O targets aligned. Run `./scripts/bundle_app.sh --verify` after building Release to check an isolated bundle.
- Stores and models are `@Observable`; `ObservableObject`, `@Published` and Combine are not used. A store any thread may write (`SettingsStore`, `ClipboardStore`) keeps its values in a `Mutex` and announces each change with `withMutation` on the main thread (`SettingsStoreTests` checks that each setting does). Code outside a view follows a value with `ObservationSubscription.observe`, which delivers in a *later* main-actor job; where something must have happened before the writer goes on, use the type's own synchronous hook (`ZenithIslandState.onChange`, `SettingsStore.addChangeHandler`).
- Building needs Xcode, not only the Command Line Tools: SwiftUI's `@State` is a macro whose plugin only Xcode has.
- SF Symbol names are strings, so the compiler cannot flag one that macOS 27 lacks: it draws nothing and logs "No symbol named …". Give a symbol newer than macOS 27 a fallback with `SymbolName.available` (Core).
- **Tests must not change the machine running them.** Services that touch the OS take an injected seam (`SystemCommandRunner` for `networksetup`/`lipo`/`codesign`/`defaults`/`lsregister`, a pasteboard, an event poster), and tests use `RecordingCommandRunner` / `FakeNetworkSetup` / `NSPasteboard.withUniqueName()`. `ClipboardStore(capacity:)` already gets a private pasteboard. The two suites that really do change things are opt-in: `ZENITH_E2E_SYSTEM=1` (`PrivacyShieldE2ETest` flips the real system proxy; `HKC-E2E` registers real global hot keys for a moment) and `ZENITH_E2E_NETWORK=1` (`PrivacyShieldLiveTest`, uses the internet). `ZENITH_E2E_SIGNING=1` (`UpdateSignatureE2ETests`) creates a throwaway keychain file (never added to the search list, deleted afterwards) to sign fake apps.
- **Testing the UI with computer use**: the tools do not list an `LSUIElement` app, so test a copy with `LSUIElement` set to false (`NSApplication.ActivationPolicy.zenith` then keeps a Dock icon), signed with the same identity so it keeps the permissions, and quit the installed Zenith first (hot keys, port 8080). It shares the installed app's settings: put back whatever a test changes.

## Architecture

Four shipping targets (`docs/architecture/ARCHITECTURE.md` is the layout contract), two small helpers (`ZenithNowPlayingAdapter`, loaded into perl; `ZenithDisplayPrivate`, an Objective-C bridge), test support and tests:

- **`ZenithFoundation`** (library): configuration, errors and logging, security policies, processes (`SystemCommand`, `StreamingCommand`), observation. No AppKit, no SwiftUI, no feature knowledge.
- **`ZenithCore`** (library): all logic, models and protocols, one folder per feature under `Features/` plus `Shared/`. It is *not* AppKit-free: `MenuBarController`, `ZenithIslandState` (SwiftUI `Color`), `NowPlayingService` etc. live here so they can be unit-tested.
- **`ZenithUI`** (library): windows, controllers, SwiftUI views and the app's life cycle. `AppLifecycle/AppComposition` lists what happens at launch and at quit, in order (`LifecycleTests` pins it; `AppDelegate` only runs it); `MenuBarRouting` and `GlobalHotKeyWiring` connect the menu bar and the Carbon global hotkeys (`HotKeyManager`, no Accessibility permission needed) to the `*Controller.shared` window controllers. `SettingsWindowController` here is only an extension that injects the SwiftUI `ZenithPreferencesView` (Core can't reference UI views).
- **`ZenithApp`** (executable `Zenith`): `main.swift` only: command line flags and the `.accessory` activation policy.
- **Tests**: `ZenithFoundationTests`, `ZenithCoreTests`, `ZenithUITests` (view models, coordinators, key and pointer rules, launch and quit order; no window), `ZenithIntegrationTests` and `ZenithArchitectureTests`. Put anything with a business rule in Core, where it can be tested.
- **Protocol + mock seams**: `*Protocol.swift` / `*Seams.swift` files in each feature define the OS-facing services (pasteboard, screen capture, sound, hotkeys, permissions, launch-at-login). Matching `Mock*`/`Simulated*` implementations live in `Sources/ZenithTestSupport/` (no shipping target links it) and make tests headless (no TCC prompts, no audio).
- **Shared instances**: older stores and controllers have a `static let shared`, used as the default argument of `init` so tests can pass their own (`SettingsStore(userDefaults:)`). A new type gets no `shared`: it takes what it needs in `init`.
- **Errors, log, security** are central, in `ZenithFoundation`: errors conform to `ZenithError`, unhandled ones go to `ErrorReporter`, `ZenithLog` is the only logger (paths, hosts and clipboard text are `.private`), and a program is started only if `ExecutablePolicy` permits it.
- Views follow macOS rather than a custom brand: `ZenithTheme.accent` is the user's accent color, colors are semantic (`Color.primary`, `ZenithTheme.groupedFill`, `.selection`), and only the island uses fixed white-on-black (`ZenithTheme.Island`). Shared pieces live in `Sources/ZenithUI/Views/Common/ZenithTheme.swift` (`ZenithIconTile`, `ZenithSectionHeader`, `ZenithShortcutText`, `ZenithKeyHint`, `zenithRowBackground`) and `Views/Settings/SettingsComponents.swift` (`ZenithSettingsSection` / `ZenithSettingsRow`, System Settings style). Shortcuts are shown menu-style (`HotKeyDefinition.menuStyleKeyEquivalent`, ⌃⌥⇧⌘ order) and the hub reads them from `SettingsStore.effectiveHotkey(for:)`.

### Localization (English, Vietnamese, zh-Hans, ja, ko, fr, de, es)

- The English text in the code is the key. `Localization/<lang>.lproj/` (`Localizable.strings`, `InfoPlist.strings` for the permission prompts) is copied into `Zenith.app/Contents/Resources` by `bundle_app.sh`, whose Info.plist lists `CFBundleLocalizations`. `swift run` has no bundle, so it is always English; to see Vietnamese, bundle and run `Zenith.app/Contents/MacOS/Zenith --render-screenshots DIR -AppleLanguages '(vi)'`.
- A literal passed to `Text`, `Button`, `.help`, `.accessibilityLabel` … is looked up; **`Text(someString)` is not**. Shared components take `LocalizedStringKey` (or a `Text` / `verbatim:` init for data). Strings built in code and every user-facing string in Core use `String(localized:)`. `ToastHUDController.show(message:)` and `DestructiveConfirmation.confirm(title:message:destructiveTitle:)` take `String.LocalizationValue`; `show(verbatim:)` / `confirm(verbatimTitle:…)` are for text that is already localized (errors, Core's strings).
- Write whole sentences per case (`count == 1 ? "1 item" : "\(n) items"`), never "\(n) \(noun)". Interpolate `String(n)` for numbers that must not get digit grouping (ports, PIDs, pixel sizes), or Vietnamese shows "8.080". Strings compared with what another app reports (Music's `"Playing"` state) must stay unlocalized.
- After adding UI text, run `scripts/check_localization.sh [lang]` (default `vi`; keys come from the compiler's `-emit-localized-strings`, as Xcode's String Catalogs do) and add the translation to every `Localization/*.lproj` (Vietnamese is written by hand; the other six were machine-assisted and follow the same keys, order and comments as `vi.lproj`). `LocalizationTableTests` checks that every translation parses and keeps its key's `%@`/`%lld` arguments.
- VoiceOver: icon-only buttons carry `.accessibilityLabel`, tappable views that are not buttons get `.isButton` and actions, and `ZenithIslandState.triggerAlert` / toasts are read aloud through `AccessibilityAnnouncer`.

## Real system, real data

- **Cleaner/purge services** (`SystemCleanerService`, `ProjectPurgeService`, `AppUninstallerService`, …) really delete files (`trashItem` / `removeItem`). Don't point them at real home-directory paths when experimenting.
- Hard limits, whatever the task (reasons are in the rule files): nothing on the scheduled scan's path may call a deleting function; a new scan target needs an entry in the deletion gate (`isPathSafeForDeletion`), never a way around it; Clean Photos only ever moves files to the Trash, after its plan and approval steps; never ask for display mirroring before the virtual display is online (the external screen goes black); never leave the system proxy pointing at a port nothing listens on; the updater never removes quarantine and never trusts anything but the signature.
- Anything that deletes, uninstalls or quits something asks first (`DestructiveConfirmation`, or a `.confirmationDialog` in Settings → Cleaner) and lists what goes. Keep it that way.
- Published pictures show made-up data only: `ScreenshotRenderer` swaps in stand-ins for this Mac's processes, ignored apps and updater state. Never publish a render that skipped one.
- Every release must be signed with the same certificate as the one before, or installed copies cannot update. Version bumps, signing, the DMG and release notes: use the `release` skill.

## Docs caveat

`PROJECT.md`, `TEST_INFRA.md`, `TEST_READY.md` and `PRODUCTION_AUDIT_REPORT.md` in `docs/history/` date from the project's earlier "GoldenGate" name (they reference `GoldenGateCore` and a missing `ORIGINAL_REQUEST.md`). Treat them as history, not as the current layout. `.agents/` and `.taste-skill/` are gitignored tooling directories.
