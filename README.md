<div align="center">

<img src="website/assets/app-icon.png" width="96" height="96" alt="">

# Zenith

**One notch. Everyday tools.**

Capture and record your screen, free up disk space and turn on encrypted DNS,<br>
all from the top of your Mac. Free and open source.

[**Download for Mac**](https://github.com/mynameisbat/zenith-macos/releases/latest) · [Try it in your browser](https://mynameisbat.github.io/zenith-macos/demo.html) · [Website](https://mynameisbat.github.io/zenith-macos/)

[![macOS 27+](https://img.shields.io/badge/macOS-27.0%2B-000000.svg?logo=apple&logoColor=white)](#install)
[![Swift 6](https://img.shields.io/badge/Swift-6.2-F05138.svg?logo=swift&logoColor=white)](docs/development.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<img src="website/assets/shots/island-page-tools.png" width="380" alt="The Zenith notch open on its Tools page">

</div>

## What it does

Zenith is a native app built with Swift, SwiftUI and AppKit. It lives in the notch (or at the top of any display), with no Dock icon and an optional menu bar icon.

### Capture, record and copy text

- **Capture** an area or the whole screen, then add arrows, boxes, text or a pixelated patch. Copy it, save it or pin it above your other windows.
- **Scrolling capture** joins a long page into one picture.
- **Record** an area, a window or the screen with system audio and your microphone, then trim it or export a GIF.
- **Copy text** out of anything on screen, including QR codes and barcodes, with Apple Vision on your Mac.

### Keep your Mac clean

- **Cleaner** for caches, logs, build folders, old installers and leftovers of deleted apps.
- **App Uninstaller**, a slimmer for unused CPU architectures, and **Clean Photos** for duplicate pictures.
- **Ports, running apps and Homebrew** in the same place.

Nothing is deleted before you see the list and confirm.

### Privacy Shield

A local proxy that looks names up over DNS-over-HTTPS, blocks trackers from lists you import and splits the TLS handshake. It is **not a VPN** and does not hide your IP address. [Read its limits](docs/features.md#7--privacy-shield-doh--anti-dpi-local-proxy) before relying on it.

### Clipboard history

<picture>
  <source srcset="website/assets/shots/clipboard-dark.png" media="(prefers-color-scheme: dark)">
  <img src="website/assets/shots/clipboard-light.png" alt="The clipboard history strip with text, code, image and link cards">
</picture>

Text, links, code, colors and images in a strip along the bottom of the screen, with search, pinning, plain-text paste and snippets. The history stays in memory only, and items that password managers mark as concealed are skipped.

### And the rest

- **In the notch:** a focus timer, your next calendar event, network speed, a shelf for files you drag to the top, a charging notice, Now Playing and the state of your AI coding agents.
- **Displays:** brightness, volume and input of external monitors, resolution and refresh rate, sharper text through HiDPI, and matching the white of two screens.
- **Keep Awake, Cleaning Mode** and **Zenith Command** (`⌃⌥C`), a search field for every tool.
- **Eight languages**, following the one set in macOS: English, Vietnamese, Simplified Chinese, Japanese, Korean, French, German and Spanish. Controls have VoiceOver labels, and alerts on the island are read aloud.

Every tool, setting and limit is described in [Features](docs/features.md).

## Install

Zenith 3.2.0 needs a Mac with Apple silicon and macOS 27.0 or later.

1. Download **`Zenith-3.2.0.dmg`** from [Releases](https://github.com/mynameisbat/zenith-macos/releases).
2. Open it and drag **Zenith.app** into **Applications**.
3. Open Zenith. macOS blocks it the first time, see below.

### First launch

Zenith is signed with its own certificate, not an Apple Developer ID, and it is **not notarized**: Apple has not checked it. macOS therefore blocks a downloaded copy the first time you open it. If you trust it:

1. Open Zenith once and dismiss the warning. Do not choose **Move to Trash**.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to the message about Zenith, then confirm.

macOS remembers the choice for that copy. Control-clicking the app and choosing **Open** no longer gets past the block; macOS 15 removed that shortcut.

The welcome guide then offers **Capture Area**, **Copy Text** or **Clipboard** and explains the permissions of the one you pick. Reopen it from **Settings → Getting started**.

<details>
<summary><b>Install from Terminal</b></summary>

```bash
# Mount DMG and copy to /Applications
hdiutil attach Zenith-3.2.0.dmg
cp -R "/Volumes/Zenith/Zenith.app" /Applications/
hdiutil detach "/Volumes/Zenith"

# Skip the first-launch block described above. Only do this if you trust the download.
xattr -dr com.apple.quarantine /Applications/Zenith.app
open /Applications/Zenith.app
```

</details>

<details>
<summary><b>On an older macOS</b></summary>

| Your macOS | Zenith |
| :--- | :--- |
| 27 or later | 3.2.0 |
| 26 | [3.1.0](https://github.com/mynameisbat/zenith-macos/releases/tag/v3.1.0) |
| 13 to 15 | [2.6.0](https://github.com/mynameisbat/zenith-macos/releases/tag/v2.6.0) |

**Zenith 2.5 or 2.6 on macOS 26 or earlier:** do not click **Install and Relaunch** for 3.2.0. Those versions do not check which macOS an update needs, so they would install one that cannot open on your Mac. If that happened, drag the previous Zenith from the Trash back to Applications. Zenith 3.0 and later check first.

</details>

### Updates

Zenith checks GitHub for a new release once a day while it runs (Settings → General → Updates; switch off **Check Automatically** to stop it) and tells you once per version. **Install and Relaunch** downloads the DMG, checks that the app inside is signed with the same certificate as the copy you are running, replaces it (the old copy goes to the Trash) and reopens Zenith; nothing is installed without that click. A copy that cannot verify an update (signed ad hoc, run from a disk image, or translocated by macOS) offers **Download…** instead, which saves the DMG in Downloads for you to install by hand. Quitting for the update turns Privacy Shield off; turn it on again afterwards.

## Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⇧⌘2` | Capture an area |
| `⇧⌘1` | Capture the whole display |
| `⌃⌥R` | Record the screen (again to stop) |
| `⌃⌥L` | Scrolling capture |
| `⌃⌥P` | Pin an area to the screen |
| `⌃⌥T` | Copy text, QR code or barcode |
| `⇧⌘V` | Clipboard history |
| `⌃⌥S` | Snippets |
| `⌃⌥C` | Zenith Command |

Change them in Settings → Shortcuts. The [full list](docs/shortcuts.md) covers the clipboard panel, the annotation editor and pinned pictures.

## Permissions

| Permission | Needed for |
| :--- | :--- |
| Screen Recording | Required for capture and recording |
| Accessibility | Optional: pasting into the front app, snippets, Cleaning Mode, scrolling on its own in a scrolling capture, media keys as a fallback |
| Automation | Optional: controlling Music and Spotify, some cleanup through Finder |
| Calendars | Optional: the next event widget |
| Microphone | Optional: your voice in recordings |
| Photos | Optional: Apple Photos in Clean Photos |

Details and how to switch each on are in [Permissions](docs/permissions.md).

## Build from source

On macOS 27 with Xcode 27 or later:

```bash
git clone https://github.com/mynameisbat/zenith-macos.git
cd zenith-macos
./scripts/setup_signing.sh   # optional, once per Mac: keeps permissions across rebuilds
./scripts/bundle_app.sh
open Zenith.app
```

Signing, releases, architecture and tests are in [Building Zenith](docs/development.md).

## License

Zenith is open source under the [MIT License](LICENSE).
