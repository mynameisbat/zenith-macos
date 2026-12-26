#!/bin/bash
# Run only the four synthetic Vision suites after swift build --build-tests.
# Treat missing summaries, empty filters and crashes as failures.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/zenith-vision-checks.XXXXXXXX")"
source scripts/test_inventory.sh
load_test_inventory || { echo "error: invalid test inventory" >&2; exit 2; }
result=0
for suite in VisionEdgeCaseTests VisionEngineTests VisionStressChallengerTests VisionChallenger2EmpiricalTests; do
    log="$work/$suite.log"
    echo "$suite"
    status=0
    python3 scripts/run_test_process.py "${SUITE_TIMEOUT:-150}" "\\.$suite/" > "$log" 2>&1 || status=$?
    if [[ "$status" == 124 ]]; then echo "TIMEOUT: $suite"; fi
    if suite_passed "$(suite_size "$suite")" "$log" "$status"; then
        grep -E 'OCR 8K RSS delta MiB|Test run with' "$log"
    else
        result=1
        grep -E 'Fatal error|recorded an issue|Test run with|error:' "$log" | head -5 || true
        tail -3 "$log"
    fi
done
exit "$result"
