#!/bin/bash
# Runs every test suite and prints a summary. All suites first run together in one `swift test --no-parallel`
# process; if that does not pass, each suite runs again in its own process, with a time limit, to name the one at
# fault, and those runs decide the result.
#
# Why not a plain `swift test`: it runs tests in parallel inside one process, and several of them block their thread
# synchronously, which starves the cooperative thread pool the code under test also needs, so it can stall for good.
# One test at a time cannot. Why not only a process per suite: starting `swift test` for each took most of the run.
#
# Environment:
#   PER_SUITE=1              go straight to one process per suite
#   ALL_TIMEOUT              seconds allowed for the single process (default 300)
#   ZENITH_STRESS=1          also run the slow stress tests (see SlowStressTests.swift)
#   SUITE_TIMEOUT            seconds allowed per suite (default 120)
#   EXPECTED_FAILING_SUITES  space-separated suites known to fail: reported as such, and they do not fail the run.
#                            A suite listed here that starts passing is called out so it can be removed.
#   SKIPPED_SUITES          space-separated suites not run at all (listed in the summary), e.g. ones that need a
#                            window server on a machine that has none
#   ONLY_SUITES              space-separated suites to run instead of all of them (for a quick check)
set -u
cd "$(dirname "$0")/.."

TIMEOUT="${SUITE_TIMEOUT:-120}"
ALL_TIMEOUT="${ALL_TIMEOUT:-300}"
EXPECTED="${EXPECTED_FAILING_SUITES:-}"
SKIPPED="${SKIPPED_SUITES:-}"

swift build --build-tests || exit 2

source scripts/test_inventory.sh || exit 2
load_test_inventory || { echo "error: invalid test inventory" >&2; exit 2; }
SUITES="$(printf '%s\n' "$INVENTORY" | cut -d ' ' -f 1 | sort)"
if [ -n "${ONLY_SUITES:-}" ]; then
    selected=""
    for name in $ONLY_SUITES; do
        if ! printf '%s\n' "$SUITES" | grep -Fxq -- "$name" || [[ " $selected " == *" $name "* ]]; then
            echo "error: unknown or repeated suite $name" >&2
            exit 2
        fi
        selected="$selected $name"
    done
    SUITES="$selected"
fi

is_expected() {
    for name in $EXPECTED; do
        [ "$name" = "$1" ] && return 0
    done
    return 1
}

is_skipped() {
    for name in $SKIPPED; do
        [ "$name" = "$1" ] && return 0
    done
    return 1
}

# Tests make throwaway UserDefaults suites (see TestDefaults.swift); each leaves a plist behind. They all start with
# "zenith.tests." and are removed here, after the writes cfprefsd still had pending for them. The other two names are
# what three tests used before they went through TestDefaults; their leftovers are swept as well.
remove_test_preferences() {
    find "$HOME/Library/Preferences" -maxdepth 1 \( -name 'zenith.tests.*.plist' \
        -o -name 'zenith-recording-*-????????-????-????-????-????????????.plist' \
        -o -name 'zenith.ai-agents.tests.*.plist' \) -delete 2>/dev/null
}
clean_test_preferences() {
    sleep 2
    remove_test_preferences
}
trap clean_test_preferences EXIT

# The tests a condition switched off are counted as run: name them, so that none goes missing unnoticed.
name_skipped_tests() {
    grep -E '^[^[:alnum:]]*Test .* skipped(\.$|: ")' "$1" | sed 's/^/    /'
}

# One process for all of them. A suite expected to fail stays out, so it cannot fail the others.
together=""
together_tests=0
together_suites=0
for suite in $SUITES; do
    if is_skipped "$suite" || is_expected "$suite"; then
        continue
    fi
    together="${together:+$together|}$suite"
    together_tests=$((together_tests + $(suite_size "$suite")))
    together_suites=$((together_suites + 1))
done

passed_together=0
failed_together=0
if [ "${PER_SUITE:-0}" != 1 ] && [ "$together_suites" -gt 0 ]; then
    log="$(mktemp)"
    python3 scripts/run_test_process.py "$ALL_TIMEOUT" "\\.(${together})/" --no-parallel >"$log" 2>&1
    code=$?
    if suite_passed "$together_tests" "$log" "$code" "$together_suites"; then
        passed_together=1
        name_skipped_tests "$log"
    else
        failed_together=1
        echo "the single-process run did not pass (exit $code, 124 is a timeout); running each suite on its own"
        reasons="$(grep -E '✘ Test "|recorded an issue|Terminating app|Fatal error' "$log" | head -10)"
        # No test failed: the process died, and what it printed last is the only clue. The log is removed below.
        [ -n "$reasons" ] || reasons="$(tail -n 25 "$log")"
        printf '%s\n' "$reasons" | cut -c1-240 | sed 's/^/    | /'
    fi
    rm -f "$log"
    remove_test_preferences
fi

total_tests=0
suite_count=0
skipped_count=0
unexpected=""

for suite in $SUITES; do
    if is_skipped "$suite"; then
        echo "skipped: $suite"
        skipped_count=$((skipped_count + 1))
        continue
    fi
    suite_count=$((suite_count + 1))
    if [ "$passed_together" = 1 ] && ! is_expected "$suite"; then
        count="$(suite_size "$suite")"
        echo "passed: $suite ($count)"
        total_tests=$((total_tests + count))
        continue
    fi
    # Output goes to a file, not a variable, so that what a hung suite printed before it was killed is not lost.
    log="$(mktemp)"
    python3 scripts/run_test_process.py "$TIMEOUT" "\\.${suite}/" >"$log" 2>&1
    code=$?
    out="$(cat "$log")"
    count="$(suite_size "$suite")"
    if [ "$code" -eq 124 ]; then
        verdict="TIMEOUT"
    elif suite_passed "$count" "$log" "$code"; then
        verdict="passed"
        echo "passed: $suite ($count)"
        name_skipped_tests "$log"
    elif grep -q 'Test run with' "$log"; then
        verdict="FAILED"
        echo "    expected $count tests, exit $code"
        grep 'Test run with' "$log" | tail -2
    else
        verdict="NO-RUN"
    fi
    rm -f "$log"
    remove_test_preferences

    if [ "$verdict" = "passed" ]; then
        total_tests=$((total_tests + count))
        if is_expected "$suite"; then
            echo "note: $suite is listed as expected-failing but passed; remove it from EXPECTED_FAILING_SUITES"
        fi
        continue
    fi

    if is_expected "$suite"; then
        echo "expected failure: $suite ($verdict)"
    else
        echo "$verdict: $suite"
        printf '%s\n' "$out" | grep -E '✘ Test "|recorded an issue' | head -5 | sed 's/^/    /'
        if [ "$verdict" = "TIMEOUT" ]; then
            # The killed process printed nothing, so find the hanging test by running each one on its own.
            echo "    running each test of $suite alone (40 s each):"
            for test_id in $(printf '%s\n' "$ALL_TESTS" | grep "\\.${suite}/"); do
                one="$(python3 scripts/run_test_process.py 40 "${test_id%()}" 2>&1)"
                one_code=$?
                if [ "$one_code" -eq 124 ]; then
                    echo "    | HANGS: $test_id"
                elif [ "$one_code" -ne 0 ] || ! printf '%s\n' "$one" | grep -Eq 'Test run with [1-9][0-9]* tests?.*passed'; then
                    echo "    | FAILED: $test_id (exit $one_code)"
                else
                    echo "    | ok ($(printf '%s\n' "$one" | grep -E 'Test run with' | tail -1 | cut -c1-80)): $test_id"
                fi
            done
        fi
        if [ "$verdict" = "NO-RUN" ] || [ "$verdict" = "TIMEOUT" ]; then
            # No summary line: the process died or hung. What it printed last is the only clue to why.
            echo "    exit code $code; last output:"
            printf '%s\n' "$out" | tail -n 25 | cut -c1-240 | sed 's/^/    | /'
        fi
        unexpected="$unexpected $suite"
    fi
done

echo
if [ "$failed_together" = 1 ] && [ -z "$unexpected" ]; then
    echo "note: the single-process run failed but every suite passed on its own; see its messages above"
fi
echo "$suite_count suites run, $skipped_count skipped, $total_tests tests passed in passing suites"
if [ -n "$unexpected" ]; then
    echo "unexpected problems in:$unexpected"
    exit 1
fi
if [ "$suite_count" -eq 0 ]; then
    echo "error: no suites ran" >&2
    exit 2
fi
echo "all suites accounted for"
