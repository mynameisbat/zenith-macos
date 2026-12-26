"""Capture one full Swift regression run for a reviewed Clean Photos candidate."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
# One bundle per test target; the evidence covers all of them.
BINARIES = [ROOT / f".build/debug/{name}.xctest/Contents/MacOS/{name}" for name in (
    "ZenithArchitectureTests", "ZenithCoreTests", "ZenithFoundationTests", "ZenithIntegrationTests", "ZenithUITests")]


def digest():
    combined = hashlib.sha256()
    for binary in BINARIES:
        combined.update(hashlib.sha256(binary.read_bytes()).digest())
    return combined.hexdigest()


def validate(data, cdhash):
    if (not isinstance(data, dict) or type(data.get("schema")) is not int or data["schema"] != 1
            or type(data.get("status")) is not int or data["status"] != 0
            or not re.fullmatch("[0-9a-f]{40}", cdhash) or data.get("cdhash") != cdhash
            or not isinstance(data.get("binary"), str)
            or not re.fullmatch("[0-9a-f]{64}", data["binary"]) or data.get("after") != data["binary"]):
        raise ValueError("Invalid run identity or exit status")
    tests = data.get("inventory")
    if (not isinstance(tests, list) or not tests or
            not all(isinstance(s, str) and re.fullmatch(r"\w+\.\w+/[^\r\n]+", s) for s in tests)
            or len(set(tests)) != len(tests)):
        raise ValueError("Missing or malformed test inventory")
    counts = Counter(t.split("/", 1)[0].split(".")[1] for t in tests)
    expected = [f"passed: {suite} ({counts[suite]})" for suite in sorted(counts)]
    expected += [f"{len(counts)} suites run, 0 skipped, {len(tests)} tests passed in passing suites",
                 "all suites accounted for"]
    if data.get("output") != expected:
        raise ValueError("Incomplete, repeated or unexpected suite results")
    return len(counts), len(tests)


def capture(cdhash, env):
    if any(env.get(k) for k in ("ONLY_SUITES", "SKIPPED_SUITES", "EXPECTED_FAILING_SUITES")):
        raise ValueError("Release regression requires an unfiltered run")
    if not re.fullmatch("[0-9a-f]{40}", cdhash):
        raise ValueError("Expected a candidate CDHash")
    def inventory():
        return sorted(subprocess.check_output(["swift", "test", "list", "--skip-build"],
                                              cwd=ROOT, env=env, text=True).splitlines())

    subprocess.run(["swift", "build", "--build-tests"], cwd=ROOT, env=env, check=True)
    binary = digest()
    tests = inventory()
    lines = []
    with subprocess.Popen(["bash", "scripts/test_each_suite.sh"], cwd=ROOT, env=env,
                          stdout=subprocess.PIPE, text=True) as runner:
        for line in runner.stdout:
            print(line, end="", flush=True)
            if line.startswith(("passed:", "FAILED:", "NO-RUN:", "TIMEOUT:", "skipped:",
                                "expected failure:", "all suites accounted for")) or " suites run," in line:
                lines.append(line.rstrip("\n"))
    if tests != inventory():
        raise ValueError("Test inventory changed during regression")
    return dict(schema=1, cdhash=cdhash, binary=binary, after=digest(),
                inventory=tests, status=runner.returncode, output=lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cdhash")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Use a new output path for every run")
    data = capture(args.cdhash, os.environ)
    suites, tests = validate(data, args.cdhash)
    payload = (json.dumps(data, sort_keys=True, indent=2) + "\n").encode()
    with args.output.open("xb") as f:
        f.write(payload)
    print(f"{suites} suites, {tests} tests, SHA256={hashlib.sha256(payload).hexdigest()}")


if __name__ == "__main__":
    main()
