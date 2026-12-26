#!/bin/bash
# Check the actual shipping artifacts, including the adapter loaded outside the main executable.
set -euo pipefail
contents="${1:?usage: verify_deployment_target.sh path/to/Zenith.app}/Contents"
minimum="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$contents/Info.plist")"
if [[ "$minimum" != "27.0" ]]; then
    echo "error: expected LSMinimumSystemVersion 27.0, got $minimum" >&2
    exit 1
fi
for binary in "$contents/MacOS/Zenith" "$contents/Frameworks/libZenithNowPlayingAdapter.dylib"; do
    targets="$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" { print $2 }' | sort -u)"
    if [[ "$targets" != "$minimum" ]]; then
        echo "error: $binary targets '$targets', expected $minimum" >&2
        exit 1
    fi
done
echo "Minimum macOS: $minimum"
