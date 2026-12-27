#!/bin/bash
# Supplement per-suite CI with one serialized, instrumented run to collect one complete profile.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/photo_foundation.sh
out="${1:?usage: check_clean_photos.sh output-directory}"
mkdir -p "$out"
build="$PWD/.build/photo-coverage"
filter='\.Photo[A-Za-z0-9]+Tests/'
swift test --enable-code-coverage --no-parallel --scratch-path "$build" --filter "$filter" 2>&1 | tee "$out/tests.log"
swift test list --skip-build --enable-code-coverage --scratch-path "$build" > "$out/inventory.txt"
xcrun llvm-cov report "$build/debug/ZenithCoreTests.xctest/Contents/MacOS/ZenithCoreTests" \
    -instr-profile="$build/debug/codecov/default.profdata" "$PWD/Sources/ZenithCore/Features/PhotoCleaner" \
    | tee "$out/coverage.txt"

strings="$(mktemp -d "${TMPDIR:-/tmp}/zenith-strings.XXXXXXXX")"
trap 'rm -rf "$strings"' EXIT
# Compile the same isolated module as the smoke test to avoid depending on SwiftPM's generated package name.
flags=(-swift-version 6 -package-name PhotoSmoke -target "$(uname -m)-apple-macosx27.0")
build_foundation "$strings" "${flags[@]}"
swiftc "${flags[@]}" -I "$strings" -emit-module -module-name ZenithCore -emit-module-path "$strings/ZenithCore.swiftmodule" \
    Sources/ZenithCore/Features/PhotoCleaner/*.swift Sources/ZenithCore/Features/Vision/*.swift Sources/ZenithCore/Features/Cleaner/CleanerWhitelistService.swift Sources/ZenithCore/Shared/ImageThumbnailService.swift
swiftc "${flags[@]}" -I "$strings" \
    -emit-localized-strings -emit-localized-strings-path "$strings" -emit-object -whole-module-optimization \
    -o "$strings/Views.o" Sources/ZenithUI/Views/PhotoCleaner/*.swift

python3 - "$out" "$strings" <<'PY' | tee "$out/acceptance.txt"
import json, re, subprocess, sys
from pathlib import Path
out, strings = map(Path, sys.argv[1:])
def require(condition, message):
    if not condition:
        raise SystemExit(message)

inventory = (out / 'inventory.txt').read_text()
cases = re.findall(r'ZenithCoreTests\.(Photo\w+Tests)/[^\n]+', inventory)
log = (out / 'tests.log').read_text()
ran = re.findall(r'Test run with (\d+) tests in (\d+) suites passed', log)
require(cases and ran == [(str(len(cases)), str(len(set(cases))))], 'Test discovery and execution counts differ')
print(f'{len(cases)} tests in {len(set(cases))} suites')
rows = [line.split('|') for line in Path('docs/features/clean-photos/traceability.md').read_text().splitlines()
        if line.startswith('| ') and '| CP-TEST-' in line]
plan = Path('docs/features/clean-photos/test-plan.md').read_text()
require(len(rows) == len(set(r[4].strip() for r in rows)) == 76, 'Unexpected traceability matrix')
due = set()
for row in rows:
    code = row[4].strip()
    require(f'| {code} |' in plan, f'Missing specification for {code}')
    if row[3].strip() in ('M1','M2','M3','M4','M5','M6','M7','M8','M9','M10'):
        due.add(code)
        require(row[5].strip() in cases, f'Missing suite for {code}')
passed = set()
for line in log.splitlines():
    if '✔ Test "' in line and ' passed after ' in line:
        passed.update(re.findall(r'CP-TEST-(?:\d{3}|(?:SAFE|NFR)-\d{2})\b', line))
require(len(due) == 76 and not (due - passed), f'Missing passed IDs: {sorted(due-passed)} (due {len(due)})')
print(f'Automated checks for {len(due)} IDs. CP-TEST-NFR-04 is synthetic here and does not establish precision or recall.')
print('For independent acceptance run scripts/evaluate_photo_similarity.sh with the locked F-AI manifest.')
print(' '.join(sorted(due)))
total = next(line.split() for line in (out / 'coverage.txt').read_text().splitlines() if line.startswith('TOTAL'))
lines, missed = map(int, total[7:9])
require(lines > 0 and (lines-missed)*100 >= 90*lines, 'PhotoCleaner line coverage below 90%')
print(f'Core lines {lines-missed}/{lines}')
keys = {item['key'] for p in strings.glob('*.stringsdata') for table in json.loads(p.read_text())['tables'].values()
        for item in table if item['key']}
require('Clean Photos' in keys and 'Cleanup report' in keys, 'Incomplete string extraction')
for lang in ['de','es','fr','ja','ko','vi','zh-Hans']:
    directory = Path('Localization') / (lang + '.lproj')
    def table(name):
        return json.loads(subprocess.check_output(['plutil','-convert','json','-o','-',directory/name]))
    values = table('Localizable.strings')
    missing = [k for k in keys if not values.get(k, '').strip()]
    require(not missing, f'{lang} missing {missing}')
    require(table('InfoPlist.strings').get('NSPhotoLibraryUsageDescription', '').strip(), f'{lang} Photos usage missing')
print(f'{len(keys)} English keys and seven translations per key')
PY
