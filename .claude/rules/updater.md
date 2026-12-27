---
paths:
  - "Sources/ZenithCore/Features/Updates/**"
  - "Sources/ZenithUI/Controllers/UpdateController.swift"
  - "Sources/ZenithUI/Views/Settings/UpdatesSettingsSection.swift"
  - "scripts/{bundle_app,sign_app,create_dmg,setup_signing}.sh"
  - "Config/Info.plist"
  - "Tests/ZenithCoreTests/UpdaterTests/**"
  - "Tests/ZenithIntegrationTests/UpdaterTests/**"
---

# Updater

Release steps are in the `release` skill.

- **Updater** (`Sources/ZenithCore/Features/Updates/`, Core; `UpdateController` + `UpdatesSettingsSection` in the app): `ZenithUpdater` checks `releases/latest` once a day while running (on by default, `UpdateSettings`; `UpdateCheckSchedule` is the pure due/notify decision, one notice per version) and installs only after the user's click and confirmation.
- Trust is the signature, nothing else: the downloaded app must satisfy the **running app's designated requirement** (`SecurityFrameworkSignatureVerifier`, Security framework, all architectures + nested code + strict + no escaping symlinks), so **every release must be signed with the same certificate** as the one before (the "Zenith Local Signing" identity from `setup_signing.sh` is now the update authority; keep a `.p12` backup; if it is lost, users install the next release by hand once).
- An ad-hoc copy (cdhash-only requirement), a translocated one, one on `/Volumes` or a read-only volume, or an unwritable location gets "Download…" (DMG to Downloads with quarantine set, opened in Finder) instead.
- `UpdateInstaller` order: re-check the release (exact `github.com/mynameisbat/zenith-macos/releases/download/<tag>/Zenith-<v>.dmg`, size cap 300 MB), download to a 0700 temp folder (redirects only to `github.com` or `*.githubusercontent.com`), exact size + SHA-256 when GitHub publishes one, `hdiutil attach -nobrowse -readonly -noautoopen -mountpoint <temp>` (detach always, `-force` fallback), copy Zenith.app into a hidden staging folder beside the installed app, verify THAT copy (identifier, announced version == bundle version > running, signature), `replaceItemAt` swap, old app to the Trash.
- It never removes quarantine and never relaunches by itself: `RelaunchHelper` (a `/bin/sh` child like `ProxyWatchdog`, PID and path as arguments, gives up after 60 s) reopens the app after `NSApp.terminate`, which restores the system proxy as any quit does; Privacy Shield is not turned back on.
- `create_dmg.sh` refuses an ad-hoc `Zenith.app` (`ZENITH_ALLOW_ADHOC_DMG=1` for a local test only).
- **Minimum macOS** (every release that raises `LSMinimumSystemVersion`, today 27.0): a release states what it needs in ONE line of its GitHub release notes, `Minimum macOS: 27.0` (`MinimumSystemMarker`, Core: any case and spacing, Markdown emphasis or a list/quote marker around it, 1–3 numbers, first valid line wins; the format is documented on that type). `create_dmg.sh` reads the value from the built app's own `LSMinimumSystemVersion` (and refuses an app without one) and prints the exact line to paste at the end of its output, so **paste it into every release's notes**; installed copies cannot be changed afterwards, so a release published without it is offered to Macs that cannot run it (only the install-time check then stops it, after the download).
- `UpdateReleaseParser` puts it in `UpdateRelease.minimumSystemVersion` (a body of the wrong type states nothing and never fails the release).
- `ZenithUpdater.performCheck`: a newer release whose minimum is above `systemVersion` (injected, default `AppVersion.runningOperatingSystem`) is **not** `availableRelease`: `phase = .requiresNewerSystem`, `unsupportedRelease` is set, there is no island notice, `lastNotifiedVersion` is untouched, `install`/`downloadForManualInstall` do nothing, and Settings → General → Updates shows "Zenith 3.0 needs macOS 26 or later. This Mac runs macOS 15.6." with only What's New (the release page).
- A release that states nothing counts as compatible.
- Second, authoritative check in `UpdateInstaller`: `checkReleaseAgain` refuses a release whose notes state a newer macOS before anything is downloaded (manual download too), and after staging `UpdateInstallPolicy.candidateRejection` compares the staged app's `LSMinimumSystemVersion` with the Mac (`.needsNewerSystem`; a key that is present but not a version is `.unreadableInfo`), so nothing is replaced.
- Tests use fake bundles in temp folders, a fake `hdiutil` and an injected verifier; `ZENITH_E2E_SIGNING=1` (`UpdateSignatureE2ETests`) signs fake apps with two identities in a throwaway keychain and runs the real verifier.
- `ScreenshotRenderer` swaps `UpdatesSettingsSection.updaterProvider` for made-up state: keep it that way.
