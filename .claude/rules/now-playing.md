---
paths:
  - "Sources/ZenithNowPlayingAdapter/**"
  - "Sources/ZenithCore/Services/{NowPlayingService,NowPlayingAdapterSource,MediaKeys}.swift"
  - "Sources/ZenithCore/Models/{NowPlayingModel,ArtworkPalette}.swift"
  - "Sources/ZenithCore/Mocks/MockNowPlayingSource.swift"
  - "Sources/ZenithApp/Views/Island/NowPlayingIslandViews.swift"
  - "Tests/ZenithCoreTests/SystemTests/{NowPlaying,ArtworkPalette}*.swift"
---

# Now Playing

- `NowPlayingService` produces `nowPlayingTrack`. Apple Music/Spotify report through `DistributedNotificationCenter` (`com.apple.Music.playerInfo`, `com.spotify.client.PlaybackStateChanged`).
- Every other app comes from the private `MediaRemote` framework, **which returns nothing (PID 0, nil info) to non-Apple-signed processes on macOS ≥ 15.4** (confirmed on 27.2 while Chrome was playing), so it is not asked in-process: `PerlNowPlayingSource` (Core) starts `/usr/bin/perl`, an Apple-signed binary, which loads `libZenithNowPlayingAdapter.dylib` (the `ZenithNowPlayingAdapter` target; `bundle_app.sh` puts it in `Contents/Frameworks`, a SwiftPM build leaves it beside the executable) with DynaLoader.
- One perl process stays up while monitoring is on, prints a JSON line per change (title, artist, position, artwork, the playing app), takes `toggle`/`next`/`previous`/`seek <seconds>` on stdin and exits when stdin closes.
- It also reports which commands the player accepts (`canNext`/`canPrevious`/`canSeek`, from `MRMediaRemoteGetSupportedCommands(queue, callback)`: passing an origin first, as the `...ForOrigin` variant takes, crashes the perl process), which become `NowPlayingTrack.canSkipNext`/`canSkipPrevious`/`canSeek`; a player that does not say keeps its buttons and gets no seeking.
- The island dims next/previous when the player does not take them, and dragging the progress bar calls `NowPlayingService.seek(to:)` (Music/Spotify over AppleScript `set player position`, anything else through the adapter).
- **There is no other detection** (the power-assertion probe, the AppleScript tab lookup and the CoreAudio listener were removed): `swift run Zenith` builds only the executable, so run `swift build` first or the adapter is missing and only Music/Spotify show; the same happens if Apple removes perl or closes this door.
- A browser is shown as the browser (the session has no URL, so YouTube/X are recognised only from the title).
- `NowPlayingService` takes the feed as `nowPlayingSource` (nil by default, `MockNowPlayingSource` in `NowPlayingAdapterTests`); `ZENITH_E2E_NOW_PLAYING_LIB=$PWD/.build/debug/libZenithNowPlayingAdapter.dylib` runs the real watcher (read-only).
- The adapter code is Zenith's own; Vorssaint's (GPL) uses the same perl trick and must not be copied.
- Controls: Music/Spotify are told over AppleScript; anything else goes through the adapter (`MRMediaRemoteSendCommand`, no permission), and gets the hardware media key (`SystemMediaKeys` in `MediaKeys.swift`, needs Accessibility) when the watcher is gone or the system refuses the command.
- The service is `@MainActor`; `startAdaptiveTicker` only moves the position of a playing track forward (1–2 s).
- The closed island's artwork tile (`ArtworkThumbnailLayerView`, 22 pt, radius 6, still) and equalizer are Core Animation layers (`EqualizerLayerView` in `NowPlayingIslandViews.swift`), not timer-driven SwiftUI, and artwork is decoded once through `IslandArtwork` (an `NSCache`; the Now Playing card's tint and glow come from `ArtworkPalette`, Core, computed once per cover and kept in the same cache entry: a 16 × 16 reduction, no blur filter, never per tick): that took a playing track from about 17% of a core to about 0.2%, so do not put a timer or a per-tick decode back.
