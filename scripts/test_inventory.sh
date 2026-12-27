# Shared by the per-suite and Vision runners. A partial list is never a baseline.
load_test_inventory() {
    ALL_TESTS="$(swift test list --skip-build)" || return 1
    INVENTORY="$(printf '%s\n' "$ALL_TESTS" | awk -F '[./]' '
        !/^[[:alnum:]_]+\.[[:alnum:]_]+\/.+/ || seen[$0]++ { exit 1 }
        { counts[$2]++ }
        END { for (name in counts) print name, counts[name] }
    ')" || return 1
    [ -n "$INVENTORY" ]
}

suite_size() {
    printf '%s\n' "$INVENTORY" | awk -v name="$1" '$1 == name { print $2 }'
}

# Require successful Swift Testing summaries that add up to exactly the selected tests and suites. Each test target
# prints one of its own, so a run over several targets has several.
suite_passed() {
    local expected="$1" log="$2" status="$3" suites="${4:-1}"
    [[ "$status" == 0 && "$expected" =~ ^[1-9][0-9]*$ ]] || return 1
    grep 'Test run with' "$log" | awk -v tests="$expected" -v suites="$suites" '
        !match($0, /Test run with [0-9]+ tests? in [0-9]+ suites? passed/) { bad = 1; next }
        { split(substr($0, RSTART, RLENGTH), word, " "); ranTests += word[4]; ranSuites += word[7] }
        END { exit !(NR > 0 && !bad && ranTests == tests && ranSuites == suites) }
    '
}
