# Zenith 🌌

[![macOS](https://img.shields.io/badge/macOS-27.0%2B-000000.svg?style=flat&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.2%20Native-F05138.svg?style=flat&logo=swift&logoColor=white)](https://swift.org)
[![Tests](https://img.shields.io/badge/Tests-Swift%20Testing-1FC16B.svg?style=flat)](https://github.com/mynameisbat/zenith-macos/actions)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Website](https://img.shields.io/badge/Website-mynameisbat.github.io%2Fzenith--macos-0F62FE.svg)](https://mynameisbat.github.io/zenith-macos/)

**Zenith** is a premium, native macOS powerhouse utility and creative workspace built entirely with **Swift 6**, **SwiftUI**, and **AppKit**.

Zenith lives on a Dynamic Island at the top of your screen, with no Dock icon and an optional menu bar icon, and brings several small utilities together in one native binary:
1. **Native Screen OCR & Barcode/QR Extractor (`⌃⌥T`)** using on-device Apple Vision, with the result copied to the clipboard.
2. **MacBook Dynamic Island & Drop Shelf** with a Now Playing display and controls (Apple Music, Spotify and browser audio), a charging HUD, and file previews.
3. **Clipboard Manager (`⌘⇧V`)** with fuzzy search, automatic exclusion of items that password managers mark as concealed, plain-text paste and optional auto-clear.
4. **Shottr-Grade Screen Capture & Annotation (`⌘⇧2`)** with a live 16x pixel Loupe magnifier.
5. **Disk cleaner, app uninstaller and process monitor (Mole-inspired)**, with a confirmation before anything is deleted.
6. **Privacy Shield**: a local proxy that looks names up over DNS-over-HTTPS and splits the TLS handshake in two. It is not a VPN and does not hide your IP address.

🗣 **Languages and accessibility:** English, Vietnamese, Simplified Chinese, Japanese, Korean, French, German and Spanish (Zenith follows the language set in macOS). Controls have VoiceOver labels, and alerts on the island are read aloud.

🌐 **Visit the official website:** [https://mynameisbat.github.io/zenith-macos/](https://mynameisbat.github.io/zenith-macos/)

---

## 📥 Download & Installation

### Option 1: Download Pre-built DMG Installer (Recommended)
**Compatibility**: Zenith 3.2.0 needs a Mac with Apple silicon and macOS 27.0 or later. On an older macOS, use the last version that supports it:

| Your macOS | Zenith |
| :--- | :--- |
| 27 or later | 3.2.0 |
| 26 | [3.1.0](https://github.com/mynameisbat/zenith-macos/releases/tag/v3.1.0) |
| 13 to 15 | [2.6.0](https://github.com/mynameisbat/zenith-macos/releases/tag/v2.6.0) |

> **Zenith 2.5 or 2.6 on macOS 26 or earlier:** do not click **Install and Relaunch** for 3.2.0. Those versions do not check which macOS an update needs, so they would install one that cannot open on your Mac. If that happened, drag the previous Zenith from the Trash back to Applications. Zenith 3.0 and later check first.

Download the latest disk image from [GitHub Releases](https://github.com/mynameisbat/zenith-macos/releases):

1. Download **`Zenith-3.2.0.dmg`**.
2. Double-click the DMG file to mount it.
3. Drag **Zenith.app** into your **Applications** folder.
4. Open Zenith from Applications. macOS blocks it the first time: see [First launch](#first-launch) below.

On first launch, choose **Capture Area**, **Copy Text** or **Clipboard**. The guide explains the selected tool’s permissions before opening it. You can skip the guide and reopen it from **Settings → Getting started**.

#### Terminal / CLI Installation
```bash
# Mount DMG and copy to /Applications
hdiutil attach Zenith-3.2.0.dmg
cp -R "/Volumes/Zenith/Zenith.app" /Applications/
hdiutil detach "/Volumes/Zenith"

# Skip the first-launch block described below. Only do this if you trust the download.
xattr -dr com.apple.quarantine /Applications/Zenith.app
open /Applications/Zenith.app
```

#### First launch
Zenith is signed with its own certificate, not an Apple Developer ID, and it is **not notarized**: Apple has not checked it. macOS therefore blocks a downloaded copy the first time you open it. If you trust it:

1. Open Zenith once and dismiss the warning. Do not choose **Move to Trash**.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway** next to the message about Zenith, then confirm.

macOS remembers the choice for that copy. Control-clicking the app and choosing **Open** no longer gets past the block; macOS 15 removed that shortcut.

#### Updates
Zenith checks GitHub for a new release once a day while it runs (Settings › General › Updates; switch off **Check Automatically** to stop it) and tells you once per version. **Install and Relaunch** downloads the DMG, checks that the app inside is signed with the same certificate as the copy you are running, replaces it (the old copy goes to the Trash) and reopens Zenith; nothing is installed without that click. A copy that cannot verify an update (signed ad hoc, run from a disk image, or translocated by macOS) offers **Download…** instead, which saves the DMG in Downloads for you to install by hand. Quitting for the update turns Privacy Shield off; turn it on again afterwards.

### Option 2: Build from Source
Build on macOS 27.0 or later with Xcode 27+ and the macOS 27 SDK or newer. The SwiftPM manifest uses tools version 6.2.

```bash
# Clone the repository
git clone https://github.com/mynameisbat/zenith-macos.git
cd zenith-macos

# Run the automated test suites, one process per suite (hermetic: they never change your system proxy, Finder
# preferences or clipboard). A single `swift test` over everything can stall; see CLAUDE.md for why.
./scripts/test_each_suite.sh

# Build and assemble Zenith.app bundle
./scripts/bundle_app.sh

# Or generate a release DMG installer
./scripts/create_dmg.sh

# Launch the app
open Zenith.app
```

#### Signing your own builds
By default `bundle_app.sh` signs ad hoc, and macOS treats every rebuild as a new app, so it asks for Accessibility, Screen Recording and Automation again. Run this once to keep them:

```bash
./scripts/setup_signing.sh
```

It creates a self-signed certificate, "Zenith Local Signing", in your login keychain (no Apple Developer account needed), and `bundle_app.sh` signs with it from then on. The first build asks you to let `codesign` use the key (choose **Always Allow**), and macOS asks for the permissions one last time. The identity lives only in that Mac's keychain (back it up from Keychain Access as a `.p12`), and it does **not** get past Gatekeeper on other Macs: that still needs a paid Developer ID and notarization. `ZENITH_SIGN_IDENTITY=-` forces ad-hoc signing.

#### Releases and the update certificate
The certificate that signs a release is what installed copies trust for automatic updates: an update is installed only if it satisfies the running app's designated requirement (`identifier "com.zenith.workspace" and certificate leaf = H"…"`). So **every release must be signed with the same "Zenith Local Signing" certificate**. Back the identity up (Keychain Access › My Certificates › Export as `.p12`) and import it on any Mac that builds releases; `create_dmg.sh` prints the certificate hash to compare and refuses an ad-hoc signed app (`ZENITH_ALLOW_ADHOC_DMG=1` builds a local test DMG anyway, never publish it). If the identity is lost or replaced (by a Developer ID, for example), installed copies refuse the next release with an error, so users have to download that one version from the releases page and install it by hand; updates work again from there. Say so in that release's notes.

---

## ✨ Key Features & Architecture

### 1. 🎛 Menu Bar Command Hub
- Opens from the Zenith icon in the menu bar, which is off by default (Settings → Dynamic Island → Behavior → Menu Bar Icon). There is no global hotkey for it; for a shortcut to every tool use Zenith Command (`⌃⌥C`, below). The whole app follows macOS: your accent color, Light and Dark mode, and the system's materials and controls.
- **Search**: type to filter quick actions and the running apps you can quit; Return runs the first action, and `boost` runs Boost.
- **Quick action tiles** (each shows the shortcut you set in Settings → Shortcuts):
  - **Capture Area** (`⇧⌘2`) with real-time Loupe magnifier.
  - **Capture Screen** (`⇧⌘1`).
  - **Copy Text** (`⌃⌥T`): OCR, QR codes and barcodes.
  - **Clipboard** (`⇧⌘V`).
  - **Cleaning Mode**: blocks the keyboard, trackpad and mouse (media and brightness keys too) so you can wipe them, behind a black or dimmed screen with a countdown. It always ends by itself (60 s by default, 15 s to 5 min in Settings → General), or early when you hold `⌃⌥⌘` for 2 seconds. Needs Accessibility; its global shortcut (`⌃⌥⇧K`) is off until you turn it on.
- **Running apps**: the heaviest user processes with their app icons, memory and CPU; quit one (after a confirmation) with its ✕ or `⌘1`–`⌘4` (`SIGTERM`, then `SIGKILL` if needed).
- **Meters**: CPU, memory, free storage and battery, plus Bluetooth accessories' battery, and the download and upload speed of your Wi-Fi or Ethernet connection. The speed is measured only while the hub is open.
- **Switches**: Privacy Shield on/off, Scan/Clean system junk (asks first) and Boost; **Settings…** and **Quit Zenith** at the bottom, as in a menu.
- **Keep Awake**: stops the Mac from sleeping (an IOKit power assertion, optionally keeping the display on too) for 15 min to 5 h or a custom time, until turned off, while chosen apps run, or while on the power adapter; a cup with the time left sits beside the notch, settings and an optional shortcut (`⌃⌥K`) are in Settings → General. It ends when Zenith quits; keeping the Mac awake with the lid closed is not supported (it needs administrator rights).

**Zenith Command (`⌃⌥C`)** is a search field for every tool: type part of a name, in English or unaccented Vietnamese, and press Return, or `⌘1`–`⌘9` for the n-th result. It opens with suggestions and the tools you used last, asks how long for Keep Awake, and asks before quitting Zenith. The dock's last button on the island opens it too.

### 2. 🔍 Native Screen OCR & Barcode/QR Extractor (`⌃⌥T`)
- **On-Device Vision**: Uses the Apple Vision framework (`VNRecognizeTextRequest`, `VNDetectBarcodesRequest`); nothing leaves your Mac.
- **Clipboard & Toast Feedback**: Snip any region of your display and the recognised text, or the payload of a QR code or barcode, is copied to the clipboard and announced with a HUD.
- **Languages**: Whatever Apple Vision supports for your system languages.
- **Actor-Isolated Concurrency Ceiling**: Throttles parallel recognition with zero memory spikes and cooperative task cancellation (`Task.isCancelled` $\rightarrow$ `VNRequest.cancel()`).

### 3. 📋 Smart Clipboard Manager (`⌘⇧V` or `⌥V`)
- **Global Hotkey (`⌘⇧V` or `⌥V`)**: Instantly opens clipboard history as a wide Liquid Glass strip docked near the bottom of the screen the pointer is on, with zero Accessibility permissions required.
- **A row of cards**, newest first, each with the icon of the app you copied from, its kind (Text, Code, Link, Color, Image), how long ago, and a live preview: the first lines of text (monospaced for commands and code), a thumbnail, a color swatch for a hex code (`#0F62FE`), or a link's host and path. The footer shows the size, character, line or pixel count and the card's `⌘1`–`⌘9` number; the selected card has an accent ring.
- **Filters**: All, Text, Links, Images and Pinned, together with search.
- **Fast search**: in-memory search over the history with Unicode-aware fuzzy matching.
- **In memory only**: the history is never written to disk, so it is empty again after Zenith quits, pinned items included. An item over 25 MB is not kept, and the history as a whole is capped at 256 MB.
- **Sensitive Data Exclusion**: ignores pasteboard items marked as concealed, transient or auto-generated (the `org.nspasteboard` markers), and anything copied while an app on your **ignored apps** list is in front. The list starts with common password managers (1Password, Bitwarden, KeePassXC, MacPass, Keychain Access, Passwords) and you edit it in Settings → General → Clipboard Privacy. The pasteboard is checked every half second and the front app is read at that moment, so a copy followed by a very fast switch to another app can be attributed to that other app.
- **Auto-clear** (Settings → General → Clipboard Privacy, off by default): empties the system clipboard 30 seconds, 1, 5 or 10 minutes after a copy, and optionally when the screen locks or the Mac goes to sleep. It clears only if the clipboard still holds that same copy, never touches Zenith's history, and also covers what Zenith itself puts on the clipboard and copies that were not kept.
- **Paste as plain text**: `⇧↵` in the clipboard panel, or **Paste as Plain Text** in a card's right-click menu. The item in the history keeps its formatting.
- **Clean links**: **Paste Clean Link** in the right-click menu removes tracking parameters (`utm_*`, `fbclid`, `gclid` and similar; `si` only on YouTube and Spotify links; `ref_src` and `ref_url` only on twitter.com and x.com). Optionally (**Clean Links When I Copy Them**, off by default) Zenith rewrites the clipboard when you copy exactly one `http(s)` link that has such parameters, and the history then stores the cleaned link. A copy that carries rich text, HTML, files, images or an app's private types is never rewritten.
- **Item Pinning (`⌘P`)**: pinned items are not pushed out by newer copies. They last until Zenith quits.
- **Text snippets** (Settings → Snippets): a name, a trigger such as `;sig` and text with `{clipboard}`, `{date}`, `{time}`, `{datetime}` (optional format, e.g. `{date:yyyy-MM-dd}`) and `{cursor}`. Typing a trigger replaces it (off by default, needs Accessibility; never in password fields, the clipboard's ignored apps or apps you exclude), and `⌃⌥S` opens a searchable snippet menu. Snippets are pasted and your clipboard is put back, without entering the history; they are saved as JSON in Application Support and can be imported and exported. If that file cannot be read, Zenith says so and sets it aside before it saves, instead of replacing it.
- **Keyboard-Driven Workflow**: a click selects, a double-click or Return pastes; `⇧↵` pastes as plain text, `⌘1`–`⌘9` instant paste, `⌘⌫` delete, `Ctrl+N` / `Ctrl+P` Emacs navigation. `←` / `→` move along the cards. Right-click a card for Paste, Paste as Plain Text, Paste Clean Link and Open Link (for links), Pin and Delete.

### 4. 📸 Precision Screen Capture & Annotation Editor (`⌘⇧2`)
- **Interactive 16x Loupe Magnifier**: Real-time pixel magnifier with center crosshairs and formatted RGB/HEX color sampling.
- **Vector Annotation Studio**:
  - Swept-wing vector arrows (`A`).
  - Solid and hollow rectangles (`R`).
  - Typography text callouts (`T`).
  - Pixelated / blur redaction tool (`B`) for sensitive tokens, and a solid black Redact box (`X`) that hides them for good.
  - Crop (`C`).
- **100% Retina Fidelity**: Exports annotations directly at native physical display backing resolution (PNG & JPEG) with zero downsampling.
- **One Window per Capture**: a new capture opens its own editor beside the ones already open, so a picture you are still annotating stays as it is.
- **Rapid Keyboard Workflow**:
  - `⌘C`: Flatten annotations, copy to clipboard, and close editor.
  - `⌘S`: Export high-resolution image to disk.
  - `⌘P`: Pin the annotated picture to the screen and close the editor.
  - `⌘Z` / `⇧⌘Z`: Full undo/redo command stack.
  - `Esc`: Dismiss editor safely.
- **Screen Recording (`⌃⌥R`)**: drag for an area, click a window, or press Return for the whole screen, then set system audio, microphone, pointer, click rings, 30/60 fps and a 3-2-1 countdown in the bar that appears. ScreenCaptureKit records into H.264 or HEVC `.mov`/`.mp4` (Settings → General → Screen Recording; saved to Movies, Desktop or a folder you choose); the system sound and the microphone (`AVAudioEngine`, on every supported macOS) are mixed into one track. Zenith's own windows are left out. A red stop button with the elapsed time sits in the menu bar (or press `⌃⌥R` again); afterwards the clip opens with Show in Finder, Trim (a trimmed copy is saved beside it) and Export as GIF (capped width and frame rate). The file is written in short pieces: if the disk fills up, Zenith stops, says why and keeps what was recorded, and after a crash everything up to the last few seconds still plays.
- **Pin to Screen (`⌃⌥P`)**: choose an area and it stays where it was, above every other window, as a reference to copy from or compare with. A picture can also be pinned from the annotation editor (pin button, `⌘P`) or from an image's context menu in the clipboard history. Drag to move it, scroll or pinch to zoom (10%–400%), `⌥`-scroll to make it see-through, arrows to nudge it; the context menu copies, saves or annotates it, sets its opacity or puts it back at actual size. Double-click or `Esc` closes it. Pins never take focus from the app you are in.
- **Scrolling Capture (`⌃⌥L`)**: drag over a page; with Accessibility allowed Zenith scrolls it for you, otherwise you scroll by hand. Frames are joined by finding their vertical overlap (a fixed toolbar or footer appears once), until the end of the page or 30,000 px, and the tall picture opens in the annotation editor.

### 5. 🏝 Dynamic Island, Now Playing & Battery HUD
- **Hardware-Aware Notch Integration**: Seamlessly integrates into MacBook display camera notches as well as external monitors with zero Mini-LED light bleed (`#06070a`).
- **Now Playing & Live Equalizer Visualizer**:
  - Track changes for **Apple Music** and **Spotify** arrive as system notifications (no polling); a light 1–2 s tick keeps the progress bar and other audio sources in sync.
  - **Left Wing**: Mini spinning vinyl disc with app badge / album artwork.
  - **Right Wing**: Animated jumping 4-bar equalizer visualizer with brand-matched dynamic color palettes.
  - **Expanded Player**: Hover over the island to reveal track metadata, a progress bar, and media controls (Play/Pause, Skip, Previous). The next and previous buttons are dimmed when the player does not take them (a video has no next track), and when the player accepts a position you can drag the progress bar to seek (Music and Spotify are sought over AppleScript, anything else through the system's Now Playing).
  - **Browser and other audio**: anything that reports to the system's Now Playing (Chrome-family browsers, Safari, Firefox, video players) is shown with its title, artist, artwork and position. macOS 15.4+ no longer gives this data to other apps directly, so Zenith reads it through a small helper library loaded by the system's own `perl`. A browser is shown under the browser's name.
  - **Controls**: Music and Spotify are controlled over AppleScript; anything else is sent the command through the system's Now Playing, which needs no permission. Only if macOS refuses that does Zenith fall back to the hardware media key, which needs the Accessibility permission (the island says so when macOS refuses it).
  - **Hover, click and swipe**: resting the pointer on the closed island makes it swell slightly, and it opens after a short delay if the pointer stays (0.1 to 1 second, 0.25 by default). A click opens it at once. On a trackpad or Magic Mouse, swipe down on the island to open it, up to close it, and sideways to change track (fingers left means next track).
  - **Tab Switcher**: Switch between Now Playing, Widgets, AI and the Shelf when more than one is there; on a notched display the tabs sit either side of the notch (icons only when there are three).
- **What is going on, and a dock of tools**: the open island shows one thing at a time (the player, the widgets, the AI agents, the staged files; the small tabs beside the notch switch between them) and under it a dock of seven coloured icons: Capture Area, Clipboard, Quick Clean, Uninstall App, the Privacy Shield and Keep Awake switches (grey while off) and, last, the button that opens Zenith Command. The line above the dock names the icon under the pointer, with its shortcut. Switch the dock off in Settings → Dynamic Island → Behavior → Tool Dock.
- **Keep Awake asks for how long**: clicking the mug while Keep Awake is off shows 15 min, 1 h, 2 h, 5 h and Until Turned Off right on the dock (or at the bottom of the Tools page); clicking it while on turns it off. While it is on, the line above the dock says how long is left when the pointer is on the mug. The other modes (while chosen apps run, while on the power adapter) are in the mug's right-click menu.
- **Your own dock**: the dock holds up to six tools of your choice, in your order, followed by the Zenith Command button (which stays, as the way to everything else). On the Tools page press **Edit**: click a tool to put it on the dock or take it off, drag the icons on the strip at the bottom to reorder them, **Reset** for the original six, **Done** when finished. Right-clicking an icon on the dock itself offers Move Left, Move Right, Remove from Dock and Edit Dock…. Every change is saved as you make it.
- **Tools page** (right-click the dock's last button and choose **Show All Tools**, or **All Tools** at the bottom of Zenith Command): every tool with its full name, in four groups (Capture, Everyday, Clean Up, System). Settings and Quit are two small buttons in the page's top corner, apart from the tools.
- **Pages**: All Tools, System and Displays open *inside* the island, which grows down to fit them but never gets wider than 380 pt, so it does not cover the menu bar's status items:
  - **Displays**: sliders for brightness and volume on each display (DDC/CI, Apple native and gamma software dimming), the input of a DDC monitor, with a link to Display Settings in Settings for resolution and refresh rate controls.
  - **System**: what the machine is doing: running apps, CPU, memory, storage and network speed (Privacy Shield and Keep Awake are switches on the dock and the Tools page, and a right-click on them gives Keep Awake's durations and Privacy Shield's settings).
  - Uninstall App, Cleaner, Ports, Homebrew, Displays and Settings are bigger than that and open Zenith's Settings window on the right tab. A page stays open when the pointer leaves it; close it with its ✕, with Escape, with the back arrow (one step back) or by clicking anywhere else. While a page is open the island takes the keyboard for its search and text fields without bringing Zenith in front, and notices use the floating panel under the page. While the island has its dock the Command Hub leaves out its quick-action grid and its Clean and Boost buttons; typing in the hub's search field still finds and runs an action.
- **No menu bar icon by default**: everything is reached from the island, and the tools that need more room open the Settings window. Opening Zenith again from Finder or Spotlight while it runs shows the settings, so there is always a way in. The icon and the Command Hub popover come back with Settings → Dynamic Island → Behavior → Menu Bar Icon, and by themselves whenever the tool dock is switched off.
- **Full-screen apps**: the island hides while an app is full screen on its display, both a real macOS full-screen Space and an app that covers the whole display with its own window (a game, a video player). Notices then use the floating panel. An app that goes full screen without a change of app is noticed only when the pointer comes near the island, a notice is about to show, or the app is activated again.
- **Behavior settings** (Settings → Dynamic Island → Behavior): Tool Dock, Menu Bar Icon, Hover Delay, Swipe Gestures and Hide in Full-Screen Apps. Each switch can be turned off.
- **Widgets** (Settings → Dynamic Island):
  - **Focus timer**: a Pomodoro-style timer (25-minute focus, 5-minute break by default, both adjustable). While it runs, a progress ring and the time left sit either side of the notch; pause, resume or stop it from the island or from Settings. When it ends the island says so (with a sound if sound effects are on) and offers the break, or the next focus session.
  - **Next calendar event**: your next timed event in the next 12 hours (or the one going on now) with how long until it starts, in its calendar's color. Off until you turn it on; macOS then asks for Calendar access. Events are read on your Mac only, through EventKit.
  - **Network speed**: download and upload speed, next to the timer and the event. Off until you turn it on. It counts Wi-Fi, Ethernet and cellular tethering only (not VPN tunnels, which would count the same bytes twice), and measures only while the Widgets tab is showing. With all three widgets on, the event's title is shortened to fit.
- **AI agents** (Settings → Dynamic Island → AI Agents, off until you turn it on): an AI tab with Claude Code, Codex and Antigravity, and a small indicator beside the notch while one of them works. It shows the project folder, the model, tokens today and in the current session, and plan limits with their reset time where the tool reports them (Codex records them in its own files; Claude Code writes them to no file, so Zenith shows them only after you turn on **Claude Code Plan Limits** under Claude Code, which adds a small status line script to `~/.claude/settings.json` that keeps nothing but the limits and keeps any status line you already had; turning it off puts your setting back. Antigravity keeps no readable token counts, so it shows its state, project and model only). A notice appears when an agent finishes a task longer than 2 minutes (adjustable). Zenith reads these tools' local logs read-only, only token counts, times, model names and folder names: prompts and replies are never read, and nothing is uploaded. It reads only what was added to a log, when macOS reports a change.
- **MagSafe & USB-C Charging HUD**:
  - Driven by an IOKit run-loop notification (`IOPSNotificationCreateRunLoopSource`), not polling.
  - A green rim-light capsule shows the battery charge and the charger wattage (e.g. `Charging • 85% (67W Charger)`).
  - An unplugged notice, a low-battery alert at 20% (at most once every 5 minutes), and a full-charge notice with the battery's Maximum Capacity.
  - A battery percentage when a Bluetooth accessory connects, as far as macOS reports it (notified by the I/O Registry, not polled).
- **Interactive Drop Shelf & Quick Look Preview**:
  - Drag any file, image, or text snippet to the top edge of your screen to park it on the notch shelf. What comes without a file of its own (a picture out of a document, a photo out of Photos) is saved as one for as long as it is on the shelf, or until you quit Zenith if you copied, opened or dragged it out. Then it is deleted, or moved to the Trash if you changed it.
  - High-resolution hover preview modal (`IslandPreviewWindowController`) with auto-dismiss lifecycle and drag-out staging.

### 6. 🧹 Disk Cleaner, App Uninstaller & Process Monitor (Mole-Inspired)
Nothing here deletes without asking: each action shows what will go (the largest items by name) and waits for your confirmation.

**Clean Photos (preview, macOS 27+).** Open Settings → Cleaner → Clean Photos or search for Clean Photos in Zenith Command. Scan selected folders and locally available originals in Apple Photos for byte-identical copies, or for similar photos, which you compare and tick one by one. Review each keeper before confirming a move to the Trash; when a photo is on this Mac and on an external drive, the copy on the Mac is the one kept by default. The system Photos library and comparisons across sources are read-only. Files in a synced or shared folder (iCloud Drive, Dropbox) also leave your other devices and the people you share with. Try a folder of sample copies first. [Usage and recovery guide in Vietnamese](docs/features/clean-photos/usage.md).

**In Settings → Cleaner** (a row of tabs: System, Projects, Installers, Leftovers, Drives). Each tab has a Scan button, a list you tick, and a confirmation that names the largest items before anything is removed.
- **System**: caches, logs and temporary files in your home folder. The Trash category is listed but unselected. It never offers Docker Desktop's virtual disk, skips Apple-managed and offline-media/sync app caches, and offers partial downloads only after a day untouched (one that is running again when you click Clean stays). The "Clean" badge in the Command Hub does the same, with the same confirmation.
- **Projects**: build folders (`node_modules`, Cargo `target`, `.build`, `venv`/`__pycache__`, `DerivedData`, `Pods`, …) of projects under `~/Projects`, `~/Code`, `~/Documents` and a few other usual folders, plus any folder you add, on another drive too. Offered only for a project type that rebuilds the folder, and `bin`/`obj`/`build`/`dist` only if Git ignores them. Links inside those folders are not followed: add the folder a link leads to if you want it searched. Moved to the Trash.
- **Installers**: `.dmg`, `.pkg`, `.iso`, `.xip` and large installer `.zip` files in Downloads and Desktop that nothing has touched for three days. A mounted disk image is left out. Moved to the Trash.
- **Leftovers**: `com.vendor.app` folders in `~/Library` whose app is gone and that nothing has touched for 30 days. **Nothing is ticked for you**: they can hold data you would want back. Moved to the Trash.
- **Drives**: Finder and Windows junk (`.DS_Store`, `._*` files, `Thumbs.db`, …) on mounted external drives (network shares and Time Machine disks are skipped). These are deleted, not trashed, and the confirmation says so. The `._` file that belongs to a protected item stays with it.

**Protected items.** Files, folders and apps you list in `~/.config/zenith/whitelist.json`, for example `{"paths": ["/Volumes/Work/keep"], "bundleIds": ["com.spotify.client"]}`, are neither offered nor removed by the cleaning tools, Clean Photos and the App Uninstaller. A folder counts whichever way it is reached, also through a symbolic link. `bundleIds` takes an app's identifier, not its name; `osascript -e 'id of app "Spotify"'` in Terminal prints it. An app listed there is not uninstalled or slimmed, and the files named after its identifier stay too, with a folder that holds one up to two levels down, as do the caches and logs that browsers, Xcode, Android Studio, the JetBrains IDEs, Cursor and Claude keep under another name. List any other folder of an app under `paths`, written out in full: patterns such as `/Volumes/Work/*` do not work. The Homebrew tab does not use the list. If Zenith cannot read the file, or finds a word or an entry in it that could not protect anything, these tools remove nothing until it is corrected or moved away, and Settings → Cleaner shows where it is and, when it can tell, the line with the mistake.

**Scheduled Scan** (Settings → Cleaner, off by default): scans every day, every week (the default) or every 30 days, only while Zenith is running and at low priority. It only scans and never deletes: cleaning still needs your click on Clean and the usual confirmation. You get one notice (on the island, or the floating toast) when at least 1 GB can be cleaned, and not again until the amount has grown by another 1 GB. Settings → Cleaner shows the last scheduled scan and when the next is due.

**Elsewhere in the app**
- **Boost** in the Command Hub purges inactive memory and flushes the DNS cache, and tells you honestly which step failed.
- **Process monitor** in the Command Hub (see section 1).
- **Port manager** (Settings → Ports, and in the Command Hub: type a port such as `3000` or `:5432`): lists the TCP ports your processes listen on (UDP optionally) with address, PID and app, and stops one after a confirmation (`SIGTERM`, then **Force Quit** if it is still running a few seconds later). Read with `lsof` when shown, never polled. Processes of other users and of macOS are not listed or cannot be stopped.
- **App Uninstaller** (Settings → Cleaner → Uninstall): pick an installed app from the list (or **Choose App…** for one outside the Applications folders) to see the app and the files it keeps in your Library, each with its size. Files that only carry the app's name start unticked, and so do all of its files while another copy of the app is installed, because that copy uses them too; right-click a row to show it in Finder. An open app is asked to quit first, and if it stays open nothing is removed. After your confirmation everything goes to the Trash. Apple's apps, Zenith itself and apps on your list of protected items are never listed.
- **App Uninstaller and Slimmer on the island**: drop an `.app` on the island shelf. *Deep Uninstall* moves the app and its leftovers to the Trash (leftovers are matched by bundle identifier, and Apple-owned entries are never touched). *Slim* removes unused CPU architectures from a copy, signs the copy on this Mac, verifies that signature, swaps it in atomically and sends the original to the Trash. A slimmed app loses its developer's signature and the hardened runtime protection that came with it, and its own updates may stop working. Both refuse an app on your list of protected items, and say so.
- **Homebrew** (Settings → Homebrew): lists installed formulae and casks with version, description and size, what is outdated, and searches Homebrew. Install, uninstall (asks first), upgrade one or all (lists them and asks) and `brew update` run one at a time, with auto-update off, a live log and a Cancel button. A cask that needs your administrator password fails with the command to copy into Terminal. Zenith never installs Homebrew itself; without it the page links to brew.sh. The Command Hub shows a Homebrew line when updates are waiting.

### 7. 🛡 Privacy Shield (DoH + Anti-DPI Local Proxy)
- **How it works**: Zenith listens on `127.0.0.1` (port 8080 by default, loopback only) and points the macOS system proxy of your primary network service at it. It looks up the name of each site you visit over **DNS-over-HTTPS** and connects to the address it gets. Your previous proxy settings are saved and put back when you switch it off, and are repaired at the next launch if Zenith was killed while it was on.
- **DoH providers**: Cloudflare, Google, Quad9, AdGuard, NextDNS, or your own endpoint. The DoH server itself is reached by its IP address (so its name is not looked up in plain DNS) and its certificate is checked against its real name.
- **Tracker blocking** (Settings → Privacy Shield, off until you turn it on): refuses connections to the domains on your lists with a `403`, before any DoH lookup is made for them, and works together with a filtering resolver (see the end of this item). There is no built-in list: you **import a hosts file** or a list of domains (`0.0.0.0 ads.example.com`, one domain per line, or `||ads.example.com^` rules; up to 50 MB), add domains to **Always Block**, and list domains under **Never Block** when a site breaks. A listed domain covers its subdomains; a name with no dot (`com`) or a public suffix (`co.uk`) is refused so one bad line cannot block a whole country. Blocked requests show in the connection log and the Activity counter. Zenith never downloads a list itself. For a much larger list that stays up to date, pick a **filtering resolver** (AdGuard DNS, or a NextDNS profile; Settings offers AdGuard with one click): it answers ad and tracker names with `0.0.0.0` / `::`, which Zenith turns into the same `403` and counts as blocked instead of connecting to your own Mac, and names under **Never Block** are then asked of an unfiltered resolver (AdGuard's unfiltered twin, or Cloudflare), so Never Block wins over the resolver too. Or download a hosts file you trust (for example Steven Black's unified hosts) and import it. If Zenith is killed or crashes while the shield is on, a small separate watchdog process switches the proxy off so your internet keeps working, and the next launch restores your own earlier settings. Run from a disk image or an external drive, Zenith warns before turning the shield on, because ejecting that volume ends the app.
- **TLS ClientHello chunker**: splits the first TLS handshake packet of a connection into two pieces (after the first 2 bytes), with a 5 ms pause between them, which can defeat simple Deep Packet Inspection.
- **Turning it off**: the system proxy is put back first, the proxy stops accepting new connections, and connections other apps already have open (a download, a stream) are allowed to finish, for up to 30 seconds, before whatever is left is closed. Quitting Zenith while the shield is on ends every connection that goes through it, because those connections end inside Zenith's process.
- **Limits**: it is not a VPN and does not hide your IP address or the addresses you connect to. It only covers traffic from apps that honour the system proxy. Tracker blocking works at the domain level only: it cannot remove an ad that is served from the same domain as the page, and it does not look inside HTTPS. The local proxy has no authentication. The anti-DPI split has not been verified against a real filtering network.
- **When to switch it off or on again**:
  - **You change networks.** Only the network service that was in use when you switched the shield on is covered. After a change from Wi-Fi to Ethernet, or when a VPN takes over, traffic can go around the shield while Zenith still shows it as on. Switch it off and on again.
  - **Your network has its own names or blocks DNS-over-HTTPS.** Every name is looked up over DNS-over-HTTPS and never by your network's own DNS. Company or home names (`intranet.example.com`, `router.lan`) do not open, and where DNS-over-HTTPS is blocked no site does.
  - **Your network needs a proxy.** An existing web proxy is replaced while the shield is on, and connections go out directly; one that needs a password is left alone and the shield does not start. SOCKS and automatic (PAC) proxy settings are neither used nor changed, so a PAC file may send traffic around the shield.
  - **The Mac lost power or crashed while it was on.** The proxy setting survives a restart, so sites do not open until Zenith runs again and repairs it. Turn on **Settings → General → Open at Login** if you keep the shield on.

### 8. 🖥 Display Controls, Resolution & Virtual Displays
- **Hardware Brightness & Volume Control (Phase 1)**:
  - Hardware **DDC/CI control** for external monitors via Apple Silicon I2C/IOAVService (brightness, volume, chip auto-detection on `0x37` or `0xB7` for DisplayPort-to-HDMI bridges).
  - Apple native `DisplayServices` for built-in Retina displays and Apple Studio/Pro displays.
  - Software **Gamma Dimmer** fallback for non-DDC screens so every monitor dims smoothly.
  - **Input switching** over DDC (VCP `0x60`): pick HDMI, DisplayPort, USB-C … from the monitor's own list of inputs (read from its capabilities string; a monitor that gives none gets the usual inputs), in Settings → Displays or the input capsule on the island's Displays page. Zenith asks first, because this Mac's picture leaves that monitor and only the monitor's own buttons switch it back. Some monitors (several LG models among them) ignore the standard command or use their own values.
  - **Match White** (Settings → Displays → White Balance → Match…): makes an external monitor's white match the built-in display's, by eye. The same patch (white, then 75/50/25% grey) fills every display and a panel asks one question at a time ("warmer, the same or cooler?", then "greener or pinker?"), halving the range with each answer, so a match takes about five answers a step; Undo, Start Over, sliders for the red, green and blue gain (VCP `0x16`/`0x18`/`0x1A`) and the monitor's own 6500 K and sRGB presets (`0x14`) are there too. Nothing is measured: a screenshot holds the same pixels on every display and a phone camera has its own white balance, so the user's eye decides. The gains apply only in the monitor's User colour mode, which Zenith switches to first, reading the gains already set there. Cancel puts those and the colour mode back, and Zenith keeps what the monitor had before its first change, for "Restore Original". It needs a monitor that takes DDC and a built-in display to compare with.
  - Dedicated Island Displays page (under 380 pt) with quick sliders.
- **Resolution & Refresh Rate Management (Phase 2)**:
  - Full desktop GUI resolution modes and refresh rates (up to 120 Hz ProMotion).
  - **15-second automatic safety revert countdown**: prevents unviewable screen blackouts when selecting unsupported display modes.
  - Dedicated Displays tab in Zenith Settings (`SettingsTab.displays`) with quick link from the Island.
- **Sharper Text on a 1080p/1440p Monitor (HiDPI, Phase 3)** (Settings → Displays → Virtual Display & HiDPI):
  - macOS draws the screen at twice the resolution on a virtual display (`CGVirtualDisplay`: 4K UHD 3840×2160, 5K UHD 5120×2880 or 2K QHD 2560×1440, picked to be twice the monitor's width when you choose the monitor), and the external monitor mirrors it, so it shows text and icons drawn at Retina density and scaled down.
  - The mirroring is for this login session only (nothing is written to your display preferences). The virtual display exists only while its monitor is connected: unplug the monitor and it is removed, plug it back and it returns. It also ends when Zenith quits, and macOS then puts the monitor back as it was. With two external monitors you choose which one. If the mirroring does not take within a few seconds, the virtual display is removed and the switch turns itself off, so no invisible screen is ever left behind for windows to get lost on.
  - It costs some extra graphics work, and a 1080p monitor gets smoother, not more detailed: it still has 1920 × 1080 pixels.

### 9. 🔊 Native Audio Feedback
- 14 customizable native macOS sound cues (Pop, Tink, Hero, Bottle, Funk, Ping, Purr, Submarine, etc.) with custom sound file import (`.wav`, `.aiff`, `.m4a`).

---

## ⌨️ Keyboard Shortcuts Reference

| Shortcut | Context | Action |
| :--- | :--- | :--- |
| **Global Hotkeys** | | *(Configurable in Settings → Shortcuts)* |
| `⌘⇧2` | Global | Start Area Screen Capture &amp; Loupe Magnifier (Preset alt: `⌘⇧X`) |
| `⌃⌥C` | Global | Open Zenith Command, the search field for every tool |
| `⌃⌥T` | Global | Screen OCR &amp; Barcode / QR Code Recognition (not `⌘⇧3`: macOS uses that for its own screenshot) |
| `⌘⇧1` | Global | Capture Entire Active Display |
| `⌃⌥R` | Global | Record the screen (press again to stop) |
| `⌃⌥L` | Global | Scrolling capture (press again to finish) |
| `⌃⌥P` | Global | Pin an area to the screen |
| `⌘⇧V` | Global | Open Clipboard History Manager (Preset alt: `⌥V`) |
| **Clipboard History Hub** | | *(Floating Panel &amp; Menu Bar)* |
| `←` / `→` (also `↑` / `↓`) | Clipboard Hub | Previous / next card (`⌥←`, `⌘←` and `⇧←` still move the search field's caret) |
| `⇞` / `⇟` (PageUp/Down) | Clipboard Hub | Scroll 5 items up / down |
| `↖` / `↘` (Home / End) | Clipboard Hub | Jump to top / bottom (also `⌘↑` / `⌘↓`) |
| `Tab` / `⇧Tab` | Clipboard Hub | Next / previous card |
| `⌃N` / `⌃P` | Clipboard Hub | Emacs style next / previous item (also `⌃J` / `⌃K`) |
| `↵` (Enter) | Clipboard Hub | Paste selected item into active application |
| `⇧↵` (Shift-Enter) | Clipboard Hub | Paste selected item as plain text (the history item keeps its formatting) |
| `⌘1` ... `⌘9` | Clipboard Hub | Quick select &amp; paste item 1–9 |
| `⌘⌫` / `⌦` | Clipboard Hub | Delete selected clip from history |
| `⌘P` | Clipboard Hub | Toggle pin status on selected clip |
| **Annotation Editor** | | *(Post-Capture Canvas)* |
| `P` | Annotation Editor | Select Pen (Freehand Draw) Tool |
| `A` | Annotation Editor | Select Arrow Tool |
| `R` | Annotation Editor | Select Rectangle Tool |
| `T` | Annotation Editor | Select Text Label Tool |
| `B` | Annotation Editor | Select Blur / Pixelate Privacy Tool |
| `X` | Annotation Editor | Select Redact Tool (solid black) |
| `C` | Annotation Editor | Select Crop Tool |
| `1` ... `8` | Annotation Editor | Quick select palette colors 1–8 |
| `[` / `]` | Annotation Editor | Decrease / Increase stroke width |
| `⌘C` | Annotation Editor | Copy annotated image to clipboard and dismiss |
| `⌘S` | Annotation Editor | Save annotated image to disk |
| `⌘P` | Annotation Editor | Pin the annotated image to the screen and dismiss |
| **Pinned Picture** | | *(after clicking it)* |
| Scroll / pinch | Pinned Picture | Zoom around the pointer (`⌘0` actual size, `⌘=` / `⌘-`) |
| `⌥` + scroll | Pinned Picture | Opacity 100% … 20% |
| `←` `→` `↑` `↓` | Pinned Picture | Nudge by 1 pt (`⇧` for 10 pt) |
| `⌘C` / `⌘S` | Pinned Picture | Copy / save the picture |
| `Esc` / double-click | Pinned Picture | Close it |
| `⌘Z` / `⇧⌘Z` | Annotation Editor | Undo / Redo drawing action |
| **General &amp; Menu Bar** | | |
| `Esc` | Any Modal / Editor | Dismiss / Cancel |
| `⌘,` | Menu Bar Hub | Open Zenith Settings |
| `⌘Q` | Menu Bar Hub | Quit Zenith |

---

## 🔒 System Permissions Guide

Zenith is designed with privacy-first principles and minimal permission requirements. Settings → Permissions shows one card per permission (Screen Recording, Accessibility, Automation, Calendars, Microphone): its state, what it is for, what still works without it and which features use it. It warns when a permission is granted but nothing you turned on uses it (today Calendars and Microphone can show that: they are the features with a switch), and hints when a feature that is on lacks its permission. It never asks for a permission itself; Automation shows as "asked per app" because macOS reports it only per target app.

1. **Screen Recording (`kTCCServiceScreenCapture`)** — **Required for Capture**:
   - Required by Apple's `ScreenCaptureKit` to capture displays, coordinate marquee crops, and sample RGB pixels in the loupe magnifier.
   - **How to enable**: macOS will prompt automatically on your first screenshot. Alternatively, open:
     *System Settings → Privacy & Security → Screen Recording → Toggle Zenith ON*.
   - **Deep Link**: `open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"`
   - After you switch it on, choose **Quit & Reopen** if macOS asks; the permission applies from the next start.

2. **Accessibility (`kTCCServiceAccessibility`)** — **Optional**:
   - **Zero-Permission Hotkeys**: Zenith uses macOS Carbon Event HotKeys for all global triggers (`⌘⇧V`, `⌘⇧2`, `⌘⇧1`), which require **zero Accessibility permissions**.
   - **What Accessibility is for**: it lets Zenith synthesize keystrokes: `⌘V` to paste a clipboard item straight into the front app (`AutoPasteService`), as a fallback, the media keys that control playback from the island, and the scroll-wheel events of a scrolling capture (without it you scroll by hand). Typed snippets and Cleaning Mode need it too.
   - Without it, selecting an item only copies it (paste with `⌘V` yourself), and if macOS refuses a playback command from the island, the media-key fallback is unavailable (it shows an "Allow Accessibility" notice).

3. **Automation (Apple Events)** — **Optional**:
   - Lets Zenith control Music and Spotify, read Music's artwork, and ask Finder to move protected leftovers to the Trash (Cleaner → Leftovers). macOS asks the first time, once per app.

4. **Calendars** — **Optional**:
   - Only for the island's "Next calendar event" widget. macOS asks when you turn the widget on in Settings → Dynamic Island, never before. Without it the widget shows how to allow it. (A build run with `swift run` has no Info.plist, so it cannot ask; use the bundled `Zenith.app`.)

5. **Microphone** — **Optional**:
   - Only for the microphone in screen recordings. macOS asks the first time you record with Microphone turned on in the recording bar, never before. Without it recordings carry the Mac's own sound only. (Like Calendars, a `swift run` build cannot ask.)

6. **Photos** — **Optional**:
   - Only for Clean Photos, when you add Apple Photos as a source. macOS asks at that moment. Zenith only reads the library; without the permission Clean Photos still works on folders. This permission has no card in Settings → Permissions.

---

## 🧪 Architecture & Quality Verification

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

Run the test suites (one process per suite, as CI does):
```bash
./scripts/test_each_suite.sh
```
CI (`.github/workflows/tests.yml`) skips four suites that create a menu-bar item or a window, because the runner has no window server; run them on a Mac with `ONLY_SUITES="MenuBarControllerTests" ./scripts/test_each_suite.sh`. Suites that touch the system or the network are opt-in: `ZENITH_E2E_SYSTEM=1` (changes the real system proxy) and `ZENITH_E2E_NETWORK=1` (uses the internet).

---

## 📄 License

Zenith is open source under the [MIT License](LICENSE).
