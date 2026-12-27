#!/bin/bash
# Native M9 acceptance probe. An unavailable graphics or Vision service fails the run.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-content.XXXXXXXX")"
flags=(-swift-version 6 -package-name PhotoContentProbe -target "$(uname -m)-apple-macosx27.0")
swiftc "${flags[@]}" -module-name ZenithCore -enable-testing -emit-module -emit-library \
    -emit-module-path "$work/ZenithCore.swiftmodule" -o "$work/libZenithCore.dylib" \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift \
    Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift
swiftc "${flags[@]}" -parse-as-library -I "$work" -L "$work" -lZenithCore -Xlinker -rpath -Xlinker "$work" \
    Tests/PhotoCleanerUI/{PhotoContentFixtures,PhotoContentProbe}.swift -o "$work/probe"
"$work/probe"
