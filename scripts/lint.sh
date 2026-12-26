#!/bin/bash
# Static checks that need no build. Exit 1 when something is wrong.
#
#   ./scripts/lint.sh          swift-format on the files changed against BASE (default origin/main)
#   ./scripts/lint.sh --all    swift-format on every file
#
# The other checks (shell and Python syntax, plists and translations) always run on everything. Files are found
# through git, so tracked files and new ones that are not ignored are checked, wherever they are.
set -uo pipefail

# swift-format's layout findings (.swift-format cannot switch them off). The code wraps and aligns by hand, so they
# are not reported; its rules, and errors such as code that does not parse, are.
LAYOUT='Indentation|Spacing|AddLines|RemoveLine|LineLength|TrailingComma|TrailingWhitespace|EndOfLineComment'

all=0
case "${1:-}" in
    --all) all=1 ;;
    "") ;;
    *) echo "usage: $0 [--all]" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.." || exit 1
failed=0
fail() { echo "lint: $1" >&2; failed=1; }

# Existing files that match the patterns, one per line.
files() {
    git -c core.quotePath=false ls-files --cached --others --exclude-standard -- "$@" |
        while IFS= read -r file; do
            if [[ -f "$file" ]]; then echo "$file"; fi
        done
}

swift_files=()
if [[ $all -eq 1 ]]; then
    while IFS= read -r file; do swift_files+=("$file"); done < <(files '*.swift')
else
    base="${BASE:-origin/main}"
    if ! merge_base="$(git merge-base "$base" HEAD)"; then
        echo "lint: no common commit with '$base'; set BASE or use --all" >&2
        exit 1
    fi
    while IFS= read -r file; do
        if [[ -f "$file" ]]; then swift_files+=("$file"); fi
    done < <({
        git -c core.quotePath=false diff --name-only --diff-filter=d "$merge_base" -- '*.swift'
        git -c core.quotePath=false ls-files --others --exclude-standard -- '*.swift'
    } | sort -u)
fi

echo "==> swift format lint (${#swift_files[@]} files)"
if [[ ${#swift_files[@]} -gt 0 ]]; then
    output="$(swift format lint --strict --configuration .swift-format "${swift_files[@]}" 2>&1)"
    status=$?
    findings="$(printf '%s\n' "$output" | grep -vE ": (error|warning): \[($LAYOUT)\] " || true)"
    if [[ -n "$findings" ]]; then
        printf '%s\n' "$findings" >&2
        fail "swift format found problems"
    elif [[ $status -gt 1 || ($status -ne 0 && -z "$output") ]]; then
        fail "swift format failed with status $status"
    fi
fi

echo "==> bash -n"
while IFS= read -r file; do
    bash -n "$file" || fail "$file"
done < <(files '*.sh')

echo "==> plutil -lint"
while IFS= read -r file; do
    plutil -lint -s "$file" || fail "$file"
done < <(files 'Config/*.plist' 'Localization/*.plist' 'Localization/*.strings')

echo "==> python syntax"
# compile() checks the syntax without writing __pycache__.
files '*.py' | python3 -c '
import sys, tokenize

failed = False
for path in sys.stdin.read().splitlines():
    try:
        with tokenize.open(path) as source:
            compile(source.read(), path, "exec")
    except (SyntaxError, ValueError) as error:
        print(f"{path}: {error}", file=sys.stderr)
        failed = True
sys.exit(1 if failed else 0)
' || fail "python syntax"

if [[ $failed -ne 0 ]]; then
    echo "lint: failed" >&2
    exit 1
fi
echo "lint: ok"
