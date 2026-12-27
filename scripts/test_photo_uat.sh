#!/bin/bash
# Synthetic files only. Never accept an existing destination or a user library.
set -euo pipefail
if [[ $# != 0 ]]; then echo 'usage: scripts/test_photo_uat.sh' >&2; exit 2; fi
cd "$(dirname "$0")/.."
source scripts/photo_foundation.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-uat.XXXXXXXX")"
flags=(-swift-version 6 -package-name PhotoUAT -target "$(uname -m)-apple-macosx27.0")
build_foundation "$work" "${flags[@]}"
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithFoundation \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift \
    Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift \
    Tests/ZenithCoreTests/PhotoCleanerTests/PhotoFixtures.swift Tests/PhotoCleanerUI/PhotoUAT.swift \
    -o "$work/run"
"$work/run"
