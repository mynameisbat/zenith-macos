---
paths:
  - "website/**"
  - ".github/workflows/deploy-pages.yml"
  - "Sources/ZenithUI/{ScreenshotRenderer,ScreenshotStandIns}.swift"
---

# Website and published screenshots

- The site in `website/` is plain HTML/CSS/JS with no third-party requests and is deployed by `deploy-pages.yml` on every push to `main`.
- `index.html` is the landing page (`landing.css`, `js/landing.js`); `demo.html` is a pretend Mac desktop on which every feature can be tried with made-up data (ES modules in `website/js/`, no build step; `core.js` has windows, menus, dialogs, shortcuts and notices, and `VERSION`, which must equal `ZenithVersion.current`).
- The landing page embeds the demo: `demo.html?preview=notch` (the island alone) and `demo.html?shot=cleaner|privacy` (one Settings window). Both ignore what the visitor saved in the demo, so check `index.html` after changing the demo.
- Preview it with a static server (`python3 -m http.server 8765 -d website`, also in `.claude/launch.json`).
- Dialogs and panels (`.scrim`, z-index 100) must stay above the island (40).
- After changing the site, raise every `v=` in the import-map block of `website/demo.html` (it versions each module) and the `?v=` on the stylesheets and `landing.js`, or browsers keep running old modules mixed with new ones.
- Its OCR reads the page's own words and its captures repaint the page into a canvas; the QR code in Sample.png is a real one (`js/qr.js`).
- Its screenshots come from `--render-screenshots`, which draws the real views in an off-screen `NSWindow` (`ImageRenderer` cannot draw text fields or scroll views).
- `ZenithCommandHubState.snapshotProvider` exists so those images show made-up processes: the hub refreshes itself from the real machine when it appears, so never publish a render that skipped it.
