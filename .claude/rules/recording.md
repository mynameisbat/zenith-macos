---
paths:
  - "Sources/ZenithCore/Features/Recording/**"
  - "Sources/ZenithUI/Recording/**"
  - "Tests/ZenithCoreTests/CaptureTests/**Record**"
  - "Tests/ZenithIntegrationTests/RecordingPipelineTests.swift"
---

# Screen recording, microphone

- `RecordingAssetWriter` appends through the macOS 26+ receivers (`inputPixelBufferReceiver`, `inputReceiver`): `appendImmediately` while recording (a picture the writer cannot take is dropped, sound waits in `pendingAudio`), the async `append` only in `finish`. The microphone uses `installAudioTap`. macOS 27 deprecates what they replaced (`AVAssetWriterInputPixelBufferAdaptor`, `isReadyForMoreMediaData`, `expectsMediaDataInRealTime`, `startWriting()`, `installTap(onBus:)`); do not set the old flag by key either.
- **Both inputs are `.sparselyInterleavedWithMainMediaData`**, which is what replaces `expectsMediaDataInRealTime`. Measured at a live pace: without it the writer takes 55 of 150 pictures (35 when the microphone is silent); with it on the sound only, sound piles up in memory while the screen stands still, because ScreenCaptureKit sends no pictures then (`REC-26`, `REC-31`).
- **H.264 in MP4 turns frame reordering off.** Reordered H.264 pictures, movie fragments and a sparse video track together make AVFoundation fail with -16341. MOV and HEVC work either way. `REC-32` records every format and codec, with and without sound: run it after any change to the writer's settings.
- `movieFragmentInterval` stays set: it is what leaves a playable file after a full disk or a crash (`REC-22`).
- `ScrollStitcher.takeImage` consumes its slices, letting each go once drawn, so joining a tall capture needs about one picture and one slice, not two pictures. It returns nil the second time.
- Tests write real files with made-up pictures and tones; none of them opens the screen or the microphone. A real recording with the microphone has to be tried by hand.
- **GIFs go through `GIFWriter`, five frames at a time.** `CGImageDestination` keeps every frame until it is finished and then needs almost three times their size (600 frames of 640 × 400: 1.7 GB; now 36 MB). Each batch starts with the last frame of the one before, which is dropped again, so the file stays as small as ImageIO's own.
