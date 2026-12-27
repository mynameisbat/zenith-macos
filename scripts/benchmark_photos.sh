#!/bin/bash
# Run optimized, offscreen scans with independent storage for each cold/warm pair.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/photo_foundation.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-benchmark.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-swift-version 6 -package-name PhotoBench -target "$(uname -m)-apple-macosx27.0" -O -whole-module-optimization)
build_foundation "$work" "${flags[@]}"
swiftc "${flags[@]}" -module-name ZenithCore -enable-testing -I "$work" -L "$work" -lZenithFoundation -emit-module -emit-library \
    -emit-module-path "$work/ZenithCore.swiftmodule" -o "$work/libZenithCore.dylib" \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithCore -lZenithFoundation -Xlinker -rpath -Xlinker "$work" \
    Sources/ZenithUI/Views/PhotoCleaner/*.swift Tests/ZenithCoreTests/PhotoCleanerTests/PhotoFixtures.swift \
    Tests/PhotoCleanerUI/PhotoBenchmark.swift -o "$work/PhotoBenchmark"
echo "F1K on disk"
"$work/PhotoBenchmark" 10
for cycle in 1 2 3; do
    echo "F10K #$cycle"
    "$work/PhotoBenchmark" 100
done
echo "F50K"
"$work/PhotoBenchmark" 500
echo "F1K focus, cold and warm"
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithCore -lZenithFoundation -Xlinker -rpath -Xlinker "$work" \
    Tests/ZenithCoreTests/PhotoCleanerTests/PhotoFakes.swift Tests/PhotoCleanerUI/PhotoFocusBenchmark.swift \
    -o "$work/PhotoFocusBenchmark"
"$work/PhotoFocusBenchmark" "$work"
