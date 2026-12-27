---
name: release
description: Cut a Zenith release - version bump, tests, signed bundle, DMG and release notes. Use when preparing, building or publishing a new version.
---

# Release Zenith

1. **Version.** The version is declared once, in `Sources/ZenithFoundation/Configuration/ZenithVersion.swift`; `--version`, `bundle_app.sh` (Info.plist) and `create_dmg.sh` read it from there. Only the DMG file name in `README.md` and `VERSION` in `website/js/core.js` are typed by hand. Then raise every `v=` in the import map of `website/demo.html`.
2. **Tests.** `./scripts/test_each_suite.sh`
3. **Signing.** Use the same certificate as the release before (the "Zenith Local Signing" identity from `./scripts/setup_signing.sh`): installed copies only accept an update that satisfies their own designated requirement. If the identity is lost, users install the next release by hand once.
4. **Bundle.** `./scripts/bundle_app.sh`, then `./scripts/bundle_app.sh --verify`.
5. **DMG.** `./scripts/create_dmg.sh`. It refuses an ad-hoc `Zenith.app` (`ZENITH_ALLOW_ADHOC_DMG=1` is for a local test only). `create_dmg.sh` makes an HFS+ image on purpose (it mounts everywhere).
6. **Release notes.** Paste the `Minimum macOS: …` line that `create_dmg.sh` prints into the notes of every release. Installed copies cannot be changed afterwards, so a release published without it is offered to Macs that cannot run it.
7. **Asset.** The updater accepts only `github.com/mynameisbat/zenith-macos/releases/download/<tag>/Zenith-<version>.dmg`, up to 300 MB.
