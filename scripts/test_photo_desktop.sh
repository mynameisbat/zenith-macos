#!/bin/bash
# Opt-in only. Use --offscreen for lifecycle checks without focus or key events. Show the Clean Photos window with synthetic data and no write adapters.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-uat-desktop.XXXXXXXX")"
flags=(-swift-version 6 -package-name PhotoDesktop -target "$(uname -m)-apple-macosx27.0")
swiftc "${flags[@]}" -module-name ZenithCore -enable-testing -emit-module -emit-library \
    -emit-module-path "$work/ZenithCore.swiftmodule" -o "$work/libZenithCore.dylib" \
    Sources/ZenithCore/PhotoCleaner/*.swift Sources/ZenithCore/Vision/*.swift \
    Sources/ZenithCore/Services/{CleanerWhitelistService,ImageThumbnailService}.swift
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithCore -Xlinker -rpath -Xlinker "$work" \
    Sources/ZenithApp/Views/PhotoCleaner/*.swift Tests/ZenithCoreTests/PhotoCleanerTests/{PhotoFakes,PhotoFixtures}.swift \
    Tests/PhotoCleanerUI/PhotoDesktop.swift -o "$work/PhotoDesktop"
"$work/PhotoDesktop" "$@"
