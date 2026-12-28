#!/bin/bash
# Offscreen only. Build the photo module and views in isolation, without starting Zenith.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/photo_foundation.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-photo-ui.XXXXXXXX")"
mkdir -p "$work/screens"
cp -R Localization/*.lproj "$work/"
flags=(-swift-version 6 -package-name PhotoSmoke -target "$(uname -m)-apple-macosx27.0")
build_foundation "$work" "${flags[@]}"
swiftc "${flags[@]}" -module-name ZenithCore -enable-testing -I "$work" -L "$work" -lZenithFoundation -emit-module -emit-library \
    -emit-module-path "$work/ZenithCore.swiftmodule" -o "$work/libZenithCore.dylib" \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithCore -lZenithFoundation -Xlinker -rpath -Xlinker "$work" \
    Sources/ZenithUI/Views/PhotoCleaner/*.swift Tests/ZenithCoreTests/PhotoCleanerTests/{PhotoFakes,PhotoFixtures}.swift \
    Tests/PhotoCleanerUI/{PhotoContentFixtures,PhotoSmoke}.swift -o "$work/PhotoSmoke"
languages=("${1:-en}")
if [[ "${1:-}" == "--all" ]]; then languages=(en vi es fr de ja ko zh-Hans); fi
for lang in "${languages[@]}"; do
    output="$work/screens"
    if [[ "${1:-}" == "--all" ]]; then output="$output/$lang"; fi
    mkdir -p "$output"
    "$work/PhotoSmoke" "$output" -AppleLanguages "($lang)"
    test "$(find "$output" -name '*.png' | wc -l)" -eq 33
done
echo "Verified fixtures in $work/screens"
