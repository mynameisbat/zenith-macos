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

# Require exactly one successful Swift Testing summary for the selected suite.
suite_passed() {
    local expected="$1" log="$2" status="$3" summary
    [[ "$status" == 0 && "$expected" =~ ^[1-9][0-9]*$ ]] || return 1
    summary="$(grep 'Test run with' "$log")" || return 1
    [[ "$summary" != *$'\n'* && "$summary" =~ Test\ run\ with\ $expected\ tests?\ in\ 1\ suite\ passed ]]
}
