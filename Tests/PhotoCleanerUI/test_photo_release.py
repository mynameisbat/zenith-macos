"""Release policy tests use only synthetic bundle metadata."""
import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from photo_release_check import blockers


class ReleaseCheckTests(unittest.TestCase):
    def setUp(self):
        self.info = dict(CFBundleIdentifier="com.zenith.workspace", CFBundleShortVersionString="3.2.0",
                         CFBundleVersion="10", LSMinimumSystemVersion="27.0", NSPhotoLibraryUsageDescription="Read photos")
        self.checks = dict(signature=True, developer_id=True, stapled=True, deployment=True,
                           hardened_runtime=True, secure_timestamp=True, matching_team=True)
        self.inventory = ["Module.One/test()"]
        self.run_data = dict(schema=1, cdhash="a"*40, binary="b"*64, after="b"*64,
                             inventory=self.inventory, status=0,
                             output=["passed: One (1)", "1 suites run, 0 skipped, 1 tests passed in passing suites",
                                     "all suites accounted for"])
        self.report = json.dumps(self.run_data).encode()
        self.proof = dict(cdhash="a"*40, review={f"D{i:02}": "verified" for i in range(1, 10)},
                          regression=hashlib.sha256(self.report).hexdigest(), update_compatibility="verified",
                          fai=dict(manifest="b"*64, tp=190, fp=10, fn=10, tn=190))

    def result(self):
        return blockers(self.info, self.checks, self.proof, "a"*40, "3.1.0", self.report, self.inventory)

    def test_m16_attestation_alone_is_insufficient(self):
        self.proof["regression"] = "verified"
        self.assertIn("regression", blockers(self.info, self.checks, self.proof, "a"*40, "3.1.0"))

    def test_regression_evidence(self):
        self.assertEqual(self.result(), [])
        self.report += b" "
        self.assertIn("regression", self.result())
        for invalid in [b"broken", b"null", b"[]", json.dumps(self.run_data | dict(status=1)).encode(),
                        json.dumps(self.run_data | dict(cdhash="f"*40)).encode()]:
            self.report = invalid
            self.proof["regression"] = hashlib.sha256(invalid).hexdigest()
            self.assertIn("regression", self.result())

    def test_incomplete_discovery(self):
        self.inventory.append("Module.Two/test()")
        self.assertIn("regression", self.result())

    def test_repeated_status_is_ambiguous(self):
        self.report = self.report.replace(b'"status": 0', b'"status": 1, "status": 0')
        self.proof["regression"] = hashlib.sha256(self.report).hexdigest()
        self.assertIn("regression", self.result())

    def test_cli_returns_structured_blocker_on_missing_inputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = subprocess.run([sys.executable, "-B", "scripts/photo_release_check.py", tmp],
                                    text=True, capture_output=True, timeout=10)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("Traceback", result.stderr)
        self.assertNotIn(tmp, result.stdout + result.stderr)
        self.assertEqual(json.loads(result.stdout), {"status": "BLOCKED", "blockers": ["invalid_input"]})

    def test_valid_and_version(self):
        self.assertEqual(self.result(), [])
        for invalid in ("3.1.0", "2.10.0", "", "3.2.0-rc"):
            self.info["CFBundleShortVersionString"] = invalid
            self.assertIn("version", self.result())
        self.info["CFBundleShortVersionString"] = "3.10.0"
        self.assertEqual(self.result(), [])

    def test_distribution(self):
        for key in self.checks:
            self.checks[key] = False
            self.assertIn(key, self.result())
            self.checks[key] = True
        for key in self.info:
            expected = "version" if key == "CFBundleShortVersionString" else "metadata"
            self.assertEqual([expected], blockers({**self.info, key: ""}, self.checks, self.proof,
                                                  "a"*40, "3.1.0", self.report, self.inventory))

    def test_distribution_chain_includes_nested_code(self):
        from photo_release_check import distribution_checks
        signed = ("CodeDirectory v=20500 flags=0x10000(runtime) hashes=1\n"
                  "Authority=Developer ID Application: Demo (ABC1234567)\n"
                  "TeamIdentifier=ABC1234567\nTimestamp=Dec 20, 2026\n")
        self.assertTrue(all(distribution_checks([signed, signed]).values()))
        for old, new, key in [("runtime", "none", "hardened_runtime"),
                              ("Timestamp=", "Signed Time=", "secure_timestamp"),
                              ("ABC1234567", "XYZ1234567", "matching_team"),
                              ("Developer ID Application:", "Apple Development:", "developer_id")]:
            with self.subTest(key=key):
                self.assertFalse(distribution_checks([signed, signed.replace(old, new)])[key])
        self.assertFalse(any(distribution_checks([]).values()))

    def test_missing_or_unbound_evidence(self):
        for key in self.proof:
            self.assertTrue(blockers(self.info, self.checks,
                                     {k:v for k,v in self.proof.items() if k != key}, "a"*40, "3.1.0",
                                     self.report, self.inventory))
        self.proof["review"]["D08"] = "pending"
        self.assertIn("D08", self.result())
        self.proof["cdhash"] = "c"*40
        self.assertIn("evidence_binding", self.result())

    def test_independent_thresholds(self):
        valid = self.proof["fai"]
        for bad in [dict(tp=189), dict(tn=189), dict(fp=11), dict(fn=34),
                    dict(fp=-1), dict(fp=True), dict(manifest="synthetic")]:
            self.proof["fai"] = {**valid, **bad}
            self.assertIn("F-AI", self.result())

    def test_reject_numeric_identifiers(self):
        self.proof["fai"]["manifest"] = 10 ** 63
        self.info["CFBundleVersion"] = 10
        self.assertIn("F-AI", self.result())
        self.assertIn("metadata", self.result())


if __name__ == "__main__":
    unittest.main()

