# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Older entries repeat the title of the
release; the [releases page](https://github.com/mynameisbat/zenith-macos/releases) has the full notes.

## [Unreleased]

Version 3.2.0, not tagged yet.

### Added

- Clean Photos (preview): finds identical and similar photos in folders and Apple Photos.
- Match White: evens out the white of external monitors over DDC.
- Getting Started guide on first launch.
- A store of its own for shelf files and island drops.
- New app icon; website landing page and a separate interactive demo.
- Zenith Command, a search-first palette for every tool.

### Changed

- The minimum macOS is 27.0.
- A click or a drag opens the island; resting the pointer on it or swiping down no longer does. Settings → Island →
  Open on Hover brings hovering back.
- Media on the island is off by default (Settings → Island → Media on the Island), and nothing watches it while off.
- Leftovers and the uninstaller say when macOS blocked a folder instead of showing it as empty; Leftovers never offers
  such a folder.
- A shorter README, with the details in `docs/`, and a redesigned landing page.
- Less memory held while idle: the clipboard strip is let go 30 s after closing, removed clips drop their pictures at
  once, and a small screenshot no longer keeps the whole screen in memory.
- Zenith rests while the screen is locked or asleep: copies made then are picked up within 5 seconds instead of half a
  second.
- Privacy Shield's safety net waits without starting a process every 2 seconds, and the player's progress bar moves only
  while it is on screen.
- Screen recording and the microphone use the macOS 27 writing and audio APIs instead of the ones it deprecates.
- Reading the coding agents' logs at launch takes a third of the time and about 15 MB instead of up to 1 GB on a day
  with 250 MB of logs; prompts, replies and tool output are skipped before decoding.
- Saving a recording as a GIF needs a few dozen megabytes of memory instead of up to 1.7 GB.
- Inside: four modules with one-way dependencies, `@Observable` everywhere, central errors, logging and security checks,
  and tests that hold the architecture (`docs/architecture/ARCHITECTURE.md`).

### Fixed

- Slimmer: re-signs without the hardened runtime, which stopped slimmed apps from loading their own frameworks.
- Uninstaller: files shared with another installed copy start unticked.
- Recording: movie fragments are written, so a full disk or a crash keeps what was recorded.
- Telemetry: CPU counters may wrap around and be sampled from several threads.
- Cleaner: the protected list is checked for every removal, and an unreadable list protects everything.
- Clipboard auto-clear goes on after a snippet is used.
- Boost clears the Quick Look thumbnail cache; before, it only reloaded the list of preview generators.
- Clean Photos: in Apple Photos, the lesser photos of a burst were counted as errors and left out, and so could be a
  photo that arrived faster than it was read.

## [3.1.0] - 2026-12-06

- Pin to Screen, monitor input switching, sharper external displays.

## [3.0.0] - 2026-11-24

- Release 3.0.0.

## [2.6.0] - 2026-11-16

- Everything on the island, app uninstaller, lighter when idle.

## [2.5.0] - 2026-11-13

- In-app updates, Now Playing for any app, clipboard privacy.

## [2.4.0] - 2026-11-08

- Network speed, tracker blocking, safer Cleaner and Privacy Shield.

## [2.3.1] - 2026-11-08

- Runs on macOS 13 (Ventura).

## [2.3.0] - 2026-11-06

- Native redesign, island widgets, Vietnamese.

## [2.2.0] - 2026-10-27

- Dynamic Island Now Playing and MagSafe battery HUD.

## [2.1.0] - 2026-10-25

- Native screen OCR, 0.0% idle CPU and smart process safety.

## [2.0.0] - 2026-10-24

- Native macOS utility suite.

[Unreleased]: https://github.com/mynameisbat/zenith-macos/compare/v3.1.0...HEAD
[3.1.0]: https://github.com/mynameisbat/zenith-macos/compare/v3.0.0...v3.1.0
[3.0.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.6.0...v3.0.0
[2.6.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.5.0...v2.6.0
[2.5.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.3.1...v2.4.0
[2.3.1]: https://github.com/mynameisbat/zenith-macos/compare/v2.3.0...v2.3.1
[2.3.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/mynameisbat/zenith-macos/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/mynameisbat/zenith-macos/releases/tag/v2.0.0
