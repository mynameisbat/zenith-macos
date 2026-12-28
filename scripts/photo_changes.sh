#!/bin/bash
# Says whether CI has to run the Clean Photos checks: prints `run=true`, or `run=false` when nothing they compile or
# read differs from BASE. Anything that cannot be compared runs them.
#
# usage: photo_changes.sh BASE_COMMIT
set -u
cd "$(dirname "$0")/.."

# Tests/PhotoCleanerUI/test_suite_runner.py checks that every source the photo scripts name is matched here.
PATHS='^(Sources/ZenithFoundation/|Sources/ZenithCore/Features/(PhotoCleaner|Vision)(/|$)|Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService\.swift$|Sources/ZenithCore/Shared/ImageThumbnailService\.swift$|Sources/ZenithUI/Views/PhotoCleaner(/|$)|Tests/PhotoCleanerUI/|Tests/ZenithCoreTests/PhotoCleanerTests/|docs/features/clean-photos/|Localization/|scripts/[^/]*photo[^/]*$|Package\.swift$|\.github/workflows/tests\.yml$)'

base="${1:-}"
# The checkout is shallow: fetch the one commit to compare with.
if [ -n "$base" ] && git fetch -q --no-tags --depth=1 origin "$base" 2>/dev/null \
    && files="$(git diff --name-only --no-renames "$base" HEAD)"; then
    if printf '%s\n' "$files" | grep -Eq "$PATHS"; then
        echo "run=true"
    else
        echo "run=false"
    fi
else
    echo "cannot compare with '$base', so the Clean Photos checks run" >&2
    echo "run=true"
fi
