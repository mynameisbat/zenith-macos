#!/bin/bash
# Independent evaluation and explicitly separate synthetic checks.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/photo_foundation.sh
case "$#:${1:-}" in
    1:--aspect-benchmark|1:--fixture-check|1:--probe|1:--benchmark|1:--vision-benchmark|1:--calibrate-synthetic) ;;
    1:/*) test -f "$1" || exit 2 ;;
    2:--validate) test -f "$2" || exit 2 ;;
    2:--build) [[ "$2" = /* && ! -e "$2" && ! -L "$2" ]] || exit 2 ;;
    *) echo "usage: $0 --fixture-check | --aspect-benchmark | --probe | --benchmark | --vision-benchmark | --calibrate-synthetic | [--validate] /absolute/path/to/manifest.json" >&2; exit 2 ;;
esac
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-visual.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
flags=(-swift-version 6 -package-name PhotoEvaluation -target "$(uname -m)-apple-macosx27.0")
build_foundation "$work" "${flags[@]}"
swiftc "${flags[@]}" -I "$work" -L "$work" -lZenithFoundation \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift \
    Tests/ZenithCoreTests/PhotoCleanerTests/PhotoFixtures.swift Tests/PhotoCleanerUI/PhotoEvaluation.swift -o "$work/evaluate"
if [[ "$1" == --build ]]; then
    ln "$work/evaluate" "$2"
else
    "$work/evaluate" "$@"
fi
