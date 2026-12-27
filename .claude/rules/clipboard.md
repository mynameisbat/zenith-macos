---
paths:
  - "Sources/ZenithCore/Features/Clipboard/**"
  - "Sources/ZenithCore/Shared/{PanelPositioner,ImageThumbnailService}.swift"
  - "Sources/ZenithUI/Views/Clipboard/**"
  - "Sources/ZenithUI/Controllers/ClipboardPanelController.swift"
  - "Sources/ZenithUI/Views/Settings/ClipboardPrivacySettingsSection.swift"
  - "Tests/ZenithCoreTests/ClipboardTests/**"
---

# Clipboard

## Privacy
- **Clipboard privacy** (`Sources/ZenithCore/Features/Clipboard/`): `ClipboardCapturePolicy.decide` skips a copy that carries the concealed/transient/auto-generated markers (`SensitivePasteboardMarker`) or that was made while an ignored app was frontmost (`ClipboardPrivacySettings.ignoredAppBundleIdentifiers`, defaults are password managers).
- While the screen is locked or asleep the poll slows to 5 s (`setSystemVisible`), looking once first so the copy made just before a lock is kept; clear-on-lock also calls `checkForChanges()` before it empties the clipboard.
- `PasteboardMonitor` polls every 0.5 s and reads the frontmost app (`FrontmostApplicationProviding`) at that moment, so a copy followed by a very fast app switch can be attributed to the wrong app.
- `ClipboardAutoClearController` empties the system pasteboard after 30 s / 1 / 5 / 10 min (default Never), only if it still holds that same copy, and optionally on lock or sleep (default off), whatever it holds then. It never touches the history, and also applies to Zenith's own writes and skipped copies. A snippet's two writes start no clear, but one that is waiting goes on until the same moment (`markOwnWrite` → `ownWriteObserver` → `noteOwnRewrite`): otherwise using a snippet leaves the password copied before it on the clipboard for good. `SnippetInserter.onWillWrite` has the monitor look first, so a copy it has not seen yet gets its own wait.
- `ClipboardPasteVariant` (plain text, cleaned link; Shift-Return in `KeyboardNavigationEngine`) never changes the stored item.
- `TrackingLinkCleaner` strips `utm_*`, `fbclid`, `gclid` etc., `si` only on YouTube/Spotify hosts, `ref_src`/`ref_url` only on twitter.com/x.com; the optional rewrite-on-copy (default off) acts only on exactly one http(s) link and leaves copies with rich text, HTML, files, images or private types alone.
- Seams: `FrontmostApplicationProviding`, `DelayScheduling` (`ManualScheduler`), `SessionLockEventSource`; `ClipboardStore.shared` is created with `startsPrivacyFeatures: true`, test stores never start them.
- `ScreenshotRenderer` swaps `ClipboardPrivacySettingsSection.settingsProvider` for made-up settings so a published picture never lists this Mac's ignored apps: keep it that way.

## Window
- **Clipboard window** (`ClipboardHistoryView`, `ClipboardCardView`, `ClipboardPanelController`): a wide strip, not a list + preview.
- The panel asks for 1200 × 372 and `PanelPositioner.dockedFrame` (Core, tested) centres it 32 pt above the bottom of the visible frame of the pointer's screen (narrower and shorter on a small one).
- It is `NSPanel` (non-activating, key, closes on losing key / Escape, auto-paste unchanged) with a clear background, and the root view is `.glassEffect(.regular, in: 34 pt rounded rect)`; the cards and capsules use `HubSurface` fills, never glass on glass.
- `show()` rebuilds the root view (`showGeneration`) so the search field takes focus and the row starts at the selected card.
- Cards are 210 × 236 (`ClipboardCardView`): header (source app icon from `ClipboardItem.sourceBundleID` through `ClipboardSourceAppIcon`, kind, `ClipboardCardContent.relativeTime`, pin), live preview, footer (meta, ⌘1–9 only for the first nine).
- Everything a card shows is `ClipboardCardContent` (Core), built once per item id in `ClipboardCardContentCache` (counting a big text's characters or lines per redraw is what it avoids); "Code" is `ClipboardItem.looksLikeCode`, a guess on top of `contentKind` (not a new kind, so the Text filter and `contentKind` are unchanged).
- `sourceBundleID` is read at the poll like the ignored-apps check (same fast-switch caveat), kept through pin/bump/re-copy, and is nil for old or unknown items (the card then draws the kind's symbol).
- A closed strip is released after 30 s (`ClipboardStripRetention`): panel, views, view model and both card caches, so a later opening builds everything again; only the search text and the filter are kept. Removed, cleared or evicted items lose their thumbnail and card text at once (`ClipboardStore.removalHandler` → `ClipboardCardCaches`), and a hidden strip drops its views then. Nothing decodes thumbnails at copy time.
- Image thumbnails are decoded once off the main thread by `ClipboardCardThumbnails.service` (its own `ImageThumbnailService`, 440 px, 64 MB, keyed by item id) and read synchronously from the cache when scrolling back.
- **← and → now move the selection** (as ↑/↓ do) and no longer reach the search field's caret; ⌥, ⌘ and ⇧ with an arrow still do.
- A click selects, a double-click pastes; the context menu is Paste, plain text, clean link, Open Link, Pin to Screen (images), Pin, Delete (the preview pane that held Open and the buttons is gone).
- `--render-screenshots` draws the strip with `drawsGlass: false` (a flat stand-in over a blob backdrop: glass has nothing to refract in an off-screen window) and made-up items whose apps are system apps, so real icons show; check the glass itself in the running app.
