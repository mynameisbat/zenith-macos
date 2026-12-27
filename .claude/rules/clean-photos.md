---
paths:
  - "Sources/ZenithCore/Features/PhotoCleaner/**"
  - "Sources/ZenithUI/Views/PhotoCleaner/**"
  - "Tests/ZenithCoreTests/PhotoCleanerTests/**"
  - "Tests/PhotoCleanerUI/**"
  - "scripts/*photo*"
---

# Clean Photos

- Clean Photos finds byte-identical and similar photos in chosen folders and in Apple Photos. Logic is in `Sources/ZenithCore/Features/PhotoCleaner`, the window in `PhotoCleanerWindowController` (App); every entry point goes through `IslandTool.cleanPhotos` or that controller.
- **This code removes people's photos.** Files only ever go to the Trash, and only through the plan and approval steps. Never add a removal path beside them, and never let a scheduled or dropped scan remove anything. Read `docs/features/clean-photos/data-safety.md` before touching removal.
- Apple Photos items are view-only: `SystemPhotoLibraryClient.protections` marks every one `.unverified`, and the selection policy refuses those.
- Which copy is kept by default is `PhotoAsset.keeperFirst`: one that can be verified, then one on this Mac before one on a drive that can go away (`Details.isExternal`, from `PhotoFolderEnvironment.external`), then protected, then oldest. Keep the drive rule above the protected one, or Smart Select offers the Mac's only copy.
- A photo with a companion file is view-only. Its two possible names (`IMG_1.xmp`, `IMG_1.JPG.xmp`) come from `PhotoFormat.companionStems`, for the listing and for the last check before the Trash alike.
- Design and algorithms: `docs/features/clean-photos/architecture.md` and `algorithms.md`. Open release blockers: `docs/features/clean-photos/reports/`. Checks: `scripts/check_clean_photos.sh`.
- **Fetching from Photos**: every `PHAsset` fetch takes `PhotoKitPolicy.fetchOptions()`. PhotoKit leaves the lesser photos of a burst out by default, so a lookup with `options: nil` cannot find what the listing found, and each one counted as an error.
- **Reading originals from Photos**: PhotoKit calls the data handler in its own loop, faster than the scan hashes. `PhotoByteGate` makes the handler wait once 64 MB are held; a fixed number of buffered pieces dropped data and counted good photos as errors. A read with a gap must always fail as a whole. After a scan with problems the log (category `photoCleaner`) has the counts by reason and the PhotoKit error codes, never a name, path or ID.
