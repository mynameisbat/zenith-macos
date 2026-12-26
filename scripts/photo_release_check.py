"""Read-only local release preflight. Never signs, uploads, installs or publishes."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
from xml.parsers.expat import ExpatError

from photo_regression import validate


def version(value):
    if isinstance(value, str) and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", value):
        return tuple(map(int, value.split(".")))
    return ()


def independent_metrics(data):
    if (not isinstance(data, dict) or not isinstance(data.get("manifest"), str) or
            not re.fullmatch("[0-9a-f]{64}", data["manifest"])):
        return False
    tp, fp, fn, tn = (data.get(key) for key in ("tp", "fp", "fn", "tn"))
    if not all(type(n) is int and n >= 0 for n in (tp, fp, fn, tn)):
        return False
    return (tp + fn >= 200 and tn + fp >= 200 and
            100 * tp >= 95 * (tp + fp) and 100 * tp >= 85 * (tp + fn))


def unique_fields(pairs):
    fields = dict(pairs)
    if len(fields) != len(pairs):
        raise ValueError("Repeated evidence field")
    return fields


def verified_run(digest, report, inventory, cdhash):
    if not report or not inventory or hashlib.sha256(report).hexdigest() != digest:
        return False
    try:
        evidence = json.loads(report, object_pairs_hook=unique_fields)
        validate(evidence, cdhash)
        return sorted(evidence["inventory"]) == sorted(inventory)
    except ValueError:
        return False


def distribution_checks(signatures):
    """Check the executable and its nested code, in addition to strict verification."""
    def every(pattern):
        return bool(signatures) and all(re.search(pattern, text, re.M) for text in signatures)

    teams = [re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", text, re.M) for text in signatures]
    return dict(
        developer_id=every(r"^Authority=Developer ID Application: .+$"),
        hardened_runtime=every(r"^CodeDirectory .*\bflags=0x[0-9a-fA-F]+\([^)]*\bruntime\b"),
        secure_timestamp=every(r"^Timestamp=.+$"),
        matching_team=bool(teams) and all(teams) and len({team[1] for team in teams}) == 1,
    )


def blockers(info, checks, proof, cdhash, previous, report=None, inventory=None):
    result = []
    if not version(previous) or version(info.get("CFBundleShortVersionString")) <= version(previous):
        result.append("version")
    if (info.get("CFBundleIdentifier") != "com.zenith.workspace" or
            info.get("LSMinimumSystemVersion") != "27.0" or
            not isinstance(info.get("CFBundleVersion"), str) or
            not re.fullmatch(r"[1-9][0-9]*", info["CFBundleVersion"]) or
            not isinstance(info.get("NSPhotoLibraryUsageDescription"), str) or
            not info["NSPhotoLibraryUsageDescription"].strip()):
        result.append("metadata")
    for name in ("signature", "deployment", "developer_id", "stapled", "hardened_runtime",
                 "secure_timestamp", "matching_team"):
        if checks.get(name) is not True:
            result.append(name)
    if not isinstance(proof, dict):
        proof = {}
    if not re.fullmatch("[0-9a-f]{40}", cdhash) or proof.get("cdhash") != cdhash:
        result.append("evidence_binding")
    if not independent_metrics(proof.get("fai")):
        result.append("F-AI")
    if not verified_run(proof.get("regression"), report, inventory, cdhash):
        result.append("regression")
    if proof.get("update_compatibility") != "verified":
        result.append("update_compatibility")
    review = proof.get("review")
    for index in range(1, 10):
        key = f"D{index:02}"
        if not isinstance(review, dict) or review.get(key) != "verified":
            result.append(key)
    return result


def run(*command):
    return subprocess.run(command, capture_output=True, text=True, timeout=60)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--proof", type=Path)
    parser.add_argument("--regression", type=Path, help="One photo_regression.py JSON report")
    parser.add_argument("--inventory", type=Path, help="Independent Swift test list from check_clean_photos.sh")
    args = parser.parse_args()
    app = args.app.resolve(strict=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    proof = json.loads(args.proof.read_bytes(), object_pairs_hook=unique_fields) if args.proof else {}
    if not isinstance(info, dict) or not isinstance(proof, dict):
        raise ValueError("Expected metadata and proof objects")
    scripts = Path(__file__).resolve().parent
    tags = run("git", "-C", scripts.parent, "tag", "--list", "v*")
    tags.check_returncode()
    previous = max((t[1:] for t in tags.stdout.splitlines() if version(t[1:])), key=version, default="")
    details = run("/usr/bin/codesign", "-dv", "--verbose=4", app)
    digest = re.search(r"^CDHash=([a-f0-9]{40})$", details.stderr, re.M)
    cdhash = digest[1] if digest else ""
    signature = run("/usr/bin/codesign", "--verify", "--deep", "--strict", app).returncode == 0
    contents = app / "Contents"
    nested = list((contents / "Frameworks").glob("*.dylib"))
    nested.extend(path for path in (contents / "MacOS").iterdir()
                  if path.name != info.get("CFBundleExecutable") and path.is_file())
    signatures = [details.stderr if details.returncode == 0 else ""]
    for path in nested:
        binary = run("/usr/bin/codesign", "-dv", "--verbose=4", path)
        signatures.append(binary.stderr if binary.returncode == 0 else "")
    checks = distribution_checks(signatures)
    checks.update(signature=signature,
                  deployment=run("bash", scripts / "verify_deployment_target.sh", app).returncode == 0,
                  stapled=signature and checks["developer_id"] and run("xcrun", "stapler", "validate", app).returncode == 0)
    report = args.regression.read_bytes() if args.regression else None
    inventory = args.inventory.read_text().splitlines() if args.inventory else None
    failures = blockers(info, checks, proof, cdhash, previous, report, inventory)
    print(json.dumps(dict(previous=previous, version=info.get("CFBundleShortVersionString"),
                          cdhash=cdhash, checks=checks, blockers=failures,
                          status="BLOCKED" if failures else "READY_FOR_REVIEW"), indent=2))
    return 1 if failures else 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, plistlib.InvalidFileException, ExpatError, RecursionError):
        print(json.dumps(dict(status="BLOCKED", blockers=["invalid_input"])))
        raise SystemExit(1)
    except subprocess.SubprocessError:
        print(json.dumps(dict(status="BLOCKED", blockers=["tool_failure"])))
        raise SystemExit(1)
