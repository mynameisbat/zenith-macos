# Building Zenith

Building, signing, releasing and testing. [Back to the README](../README.md).

## Build from source
Build on macOS 27.0 or later with Xcode 27+ and the macOS 27 SDK or newer. The SwiftPM manifest uses tools version 6.2.

```bash
# Clone the repository
git clone https://github.com/mynameisbat/zenith-macos.git
cd zenith-macos

# Run the automated test suites, all in one serial process (hermetic: they never change your system proxy, Finder
# preferences or clipboard). A single `swift test` over everything can stall; see CLAUDE.md for why.
./scripts/test_each_suite.sh

# Build and assemble Zenith.app bundle
./scripts/bundle_app.sh

# Or generate a release DMG installer
./scripts/create_dmg.sh

# Launch the app
open Zenith.app
```

### Signing your own builds
By default `bundle_app.sh` signs ad hoc, and macOS treats every rebuild as a new app, so it asks for Accessibility, Screen Recording and Automation again. Run this once to keep them:

```bash
./scripts/setup_signing.sh
```

It creates a self-signed certificate, "Zenith Local Signing", in your login keychain (no Apple Developer account needed), and `bundle_app.sh` signs with it from then on. The first build asks you to let `codesign` use the key (choose **Always Allow**), and macOS asks for the permissions one last time. The identity lives only in that Mac's keychain (back it up from Keychain Access as a `.p12`), and it does **not** get past Gatekeeper on other Macs: that still needs a paid Developer ID and notarization. `ZENITH_SIGN_IDENTITY=-` forces ad-hoc signing.

### Releases and the update certificate
The certificate that signs a release is what installed copies trust for automatic updates: an update is installed only if it satisfies the running app's designated requirement (`identifier "com.zenith.workspace" and certificate leaf = H"…"`). So **every release must be signed with the same "Zenith Local Signing" certificate**. Back the identity up (Keychain Access › My Certificates › Export as `.p12`) and import it on any Mac that builds releases; `create_dmg.sh` prints the certificate hash to compare and refuses an ad-hoc signed app (`ZENITH_ALLOW_ADHOC_DMG=1` builds a local test DMG anyway, never publish it). If the identity is lost or replaced (by a Developer ID, for example), installed copies refuse the next release with an error, so users have to download that one version from the releases page and install it by hand; updates work again from there. Say so in that release's notes.

## Architecture and tests

Zenith is engineered with clean modularity and strict Swift 6 concurrency safety:

```mermaid
graph TD
    subgraph UI_Layer [ZenithUI - macOS Native UI Layer]
        NSApp[NSApplication .accessory]
        MenuHub[Zenith Command Hub Popover]
        NotchHUD[Dynamic Island & Drop Shelf]
        ClipPanel[Clipboard History Panel]
        CapOverlay[Screen Capture Overlay & Loupe]
        OCRCoordinator[Screen OCR Coordinator]
        AnnotWin[Annotation Editor Window]
        PrefWin[Zenith Preferences Window]
    end

    subgraph Core_Layer [ZenithCore - Headless Service Engines]
        ClipStore[Clipboard Store & Ingestion Engine]
        FuzzySearch[Sub-millisecond Fuzzy Search]
        HotKeys[Carbon HotKey Manager Zero-Perms]
        SCKit[ScreenCaptureKit Manager]
        Loupe[Pixel Loupe 16x & RGB Sampler]
        VisionEngine[Apple Vision OCR & QR Engine]
        VisionLimiter[Actor Concurrency Limiter]
        AnnotEngine[Vector Annotation Engine & Undo Stack]
        ExportService[High-DPI Retina Image Exporter]
        DoHProxy[DoH Local Proxy & TLS Chunker]
        PurgeService[Cleaner tools & Uninstaller]
        Telemetry[Mach Kernel Memory & Top CPU Hogs]
        AudioMgr[Audio Feedback Manager]
        Perms[System Permissions & Deep Links]
    end

    subgraph Test_Layer [Test targets]
        T1[Tier 1: Feature Coverage]
        T2[Tier 2: Boundary & Corner Cases]
        T3[Tier 3: Cross-Feature Interactions]
        T4[Tier 4: Adversarial Stress & Concurrency Torture]
        T5[M5-M7: Adversarial Hardening & Leak Verification]
        T6[Tier 5: Vision Engine & 5 Critical Edge Cases]
    end

    subgraph Base_Layer [ZenithFoundation]
        Base[Processes, version, ground-level helpers]
    end

    UI_Layer --> Core_Layer
    Core_Layer --> Base_Layer
    Test_Layer -.-> Core_Layer
```

```
┌────────────────────────────────────────────────────────┐
│                ZenithApp (Executable)                  │
│  - main.swift: command line flags, NSApplication       │
└───────────────────────────┬────────────────────────────┘
                            │
┌───────────────────────────▼────────────────────────────┐
│                  ZenithUI (Library)                    │
│  - Menu Bar, Dynamic Island, windows and SwiftUI views │
└───────────────────────────┬────────────────────────────┘
                            │ consumes
┌───────────────────────────▼────────────────────────────┐
│                 ZenithCore (Library)                   │
│  - Features/<name>: models, services, OS adapters      │
│  - Apple Vision OCR & Barcode, ScreenCaptureKit        │
│  - Deep Purge, TLS Chunker, Hardware Telemetry         │
└───────────────────────────┬────────────────────────────┘
                            │
┌───────────────────────────▼────────────────────────────┐
│               ZenithFoundation (Library)               │
│  - No AppKit, no SwiftUI, no feature knowledge         │
└────────────────────────────────────────────────────────┘

Tests/<Target>Tests, plus integration and architecture tests;
mocks and fakes are in ZenithTestSupport, which never ships.
```

Run the test suites (as CI does; about 1-2 minutes):
```bash
./scripts/test_each_suite.sh
```
CI (`.github/workflows/tests.yml`) skips four suites that create a menu-bar item or a window, because the runner has no window server; run them on a Mac with `ONLY_SUITES="MenuBarControllerTests" ./scripts/test_each_suite.sh`. Suites that touch the system or the network are opt-in: `ZENITH_E2E_SYSTEM=1` (changes the real system proxy) and `ZENITH_E2E_NETWORK=1` (uses the internet).
