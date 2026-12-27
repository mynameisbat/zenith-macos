#!/bin/bash
# Opt-in only. Use --offscreen for lifecycle checks without focus or key events. Show the Clean Photos window with synthetic data and no write adapters.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/photo_foundation.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-uat-desktop.XXXXXXXX")"
flags=(-swift-version 6 -package-name PhotoDesktop -target "$(uname -m)-apple-macosx27.0")
build_foundation "$work" "${flags[@]}"
swiftc "${flags[@]}" -module-name ZenithCore -enable-testing -I "$work" -L "$work" -lZenithFoundation -emit-module -emit-library \
    -emit-module-path "$work/ZenithCore.swiftmodule" -o "$work/libZenithCore.dylib" \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift \
    Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithCore -lZenithFoundation -Xlinker -rpath -Xlinker "$work" \
    Sources/ZenithUI/Views/PhotoCleaner/*.swift Tests/ZenithCoreTests/PhotoCleanerTests/{PhotoFakes,PhotoFixtures}.swift \
    Tests/PhotoCleanerUI/PhotoDesktop.swift -o "$work/PhotoDesktop"
"$work/PhotoDesktop" "$@"
