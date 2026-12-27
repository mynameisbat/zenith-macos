# System permissions

What Zenith asks macOS for, and why. [Back to the README](../README.md).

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
