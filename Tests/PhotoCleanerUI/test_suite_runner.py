"""Regression checks using a throwaway Swift CLI, no live test helpers."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class RunnerTests(unittest.TestCase):
    def test_inventory_contract(self):
        with tempfile.TemporaryDirectory() as tmp:
            swift = Path(tmp) / "swift"
            swift.write_text("""#!/bin/bash
case "$*" in
    build*) exit 0 ;;
    "test list"*) printf '%s\\n' "$LIST"; exit "$LIST_STATUS" ;;
    *) echo "Test run with 1 test in 1 suite passed" ;;
esac""")
            swift.chmod(0o700)
            one = "Module.Good/first()"
            base = dict(os.environ, HOME=tmp, TMPDIR=tmp, PATH=tmp + ":" + os.environ["PATH"],
                        LIST=one, LIST_STATUS="0", PER_SUITE="0", ONLY_SUITES="", SKIPPED_SUITES="", EXPECTED_FAILING_SUITES="")
            for changes in [
                dict(LIST_STATUS="1"), dict(LIST=one+"\nModule.Good/second()"),
                dict(LIST=one+"\n"+one), dict(LIST=one+"\nmalformed"),
                dict(ONLY_SUITES="Good Missing"), dict(ONLY_SUITES="Good Good"),
                dict(SKIPPED_SUITES="Good"),
            ]:
                with self.subTest(changes=changes):
                    result = subprocess.run(["bash", "scripts/test_each_suite.sh"], env=base | changes,
                                            capture_output=True, text=True, timeout=15)
                    self.assertNotEqual(result.returncode, 0, result.stdout)
            names = ["VisionEdgeCaseTests", "VisionEngineTests", "VisionStressChallengerTests",
                     "VisionChallenger2EmpiricalTests"]
            listing = "\n".join(f"Module.{name}/first()" for name in names)
            for extra in ("", "\nModule.VisionEngineTests/second()"):
                result = subprocess.run(["bash", "scripts/test_photo_vision.sh"], env=base | dict(LIST=listing + extra),
                                        capture_output=True, text=True, timeout=15)
                self.assertEqual(result.returncode, int(bool(extra)), result.stdout)

    def test_isolation_and_reporting(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for tool, contents in {
                "swift": r"""case "$*" in
    build*) exit 0 ;;
    "test list"*) printf 'Module.Stuck/test()\nModule.FalseGreen/test()\nModule.Good/test()\n' ;;
    *Stuck/*test*) exit 1 ;;
    *Stuck*) exec sleep 5 ;;
    *FalseGreen*) echo 'Test run with 1 test in 1 suite passed'; exit 1 ;;
    *Good*) echo 'Test run with 1 test in 1 suite passed' ;;
esac""",
                "pkill": 'touch "$HOME/broad-kill"'
            }.items():
                path = root / tool
                path.write_text("#!/bin/bash\n" + contents + "\n")
                path.chmod(0o700)
            env = dict(os.environ, HOME=tmp, TMPDIR=tmp, PATH=tmp + ":" + os.environ["PATH"],
                       SUITE_TIMEOUT="1", ALL_TIMEOUT="1", PER_SUITE="0", ONLY_SUITES="", SKIPPED_SUITES="", EXPECTED_FAILING_SUITES="")
            result = subprocess.run(["bash", "scripts/test_each_suite.sh"], env=env, text=True,
                                    capture_output=True, timeout=20)
            self.assertEqual(result.returncode, 1, result.stdout)
            self.assertIn("TIMEOUT: Stuck", result.stdout)
            self.assertFalse((root / "broad-kill").exists())
            self.assertIn("FAILED: FalseGreen", result.stdout)
            self.assertIn("FAILED: Module.Stuck/test()", result.stdout)
            self.assertIn("1 tests passed in passing suites", result.stdout)

    def test_single_process_and_fallback(self):
        with tempfile.TemporaryDirectory() as tmp:
            swift = Path(tmp) / "swift"
            swift.write_text(r"""#!/bin/bash
case "$*" in
    build*) exit 0 ;;
    "test list"*) printf 'Module.One/test()\nModule.Two/test()\n'; exit 0 ;;
esac
echo "$*" >> "$HOME/runs"
case "$*" in
    *--no-parallel*) printf "$TOGETHER_OUTPUT"; exit "$TOGETHER_STATUS" ;;
    *) echo 'Test run with 1 test in 1 suite passed' ;;
esac
""")
            swift.chmod(0o700)
            env = dict(os.environ, HOME=tmp, TMPDIR=tmp, PATH=tmp + ":" + os.environ["PATH"], ALL_TIMEOUT="10",
                       SUITE_TIMEOUT="10", ONLY_SUITES="", SKIPPED_SUITES="", EXPECTED_FAILING_SUITES="")
            one = "Test run with 2 tests in 2 suites passed\\n"
            # Each test target prints its own summary.
            split = "Test run with 1 test in 1 suite passed\\n" * 2
            short = "Test run with 1 test in 1 suite passed\\n"
            failing = short + "Test run with 1 test in 1 suite failed\\n"
            for status, per_suite, output, runs in [("0", "0", one, 1), ("0", "0", split, 1), ("0", "0", short, 3),
                                                    ("0", "0", failing, 3), ("1", "0", one, 3), ("0", "1", one, 2)]:
                with self.subTest(status=status, per_suite=per_suite, output=output):
                    (Path(tmp) / "runs").write_text("")
                    result = subprocess.run(["bash", "scripts/test_each_suite.sh"], text=True, capture_output=True,
                                            env=env | dict(TOGETHER_STATUS=status, TOGETHER_OUTPUT=output,
                                                       PER_SUITE=per_suite), timeout=20)
                    self.assertEqual(result.returncode, 0, result.stdout)
                    self.assertEqual(len((Path(tmp) / "runs").read_text().splitlines()), runs)
                    self.assertIn("passed: One (1)\npassed: Two (1)", result.stdout)
                    self.assertIn("2 suites run, 0 skipped, 2 tests passed in passing suites", result.stdout)
                    self.assertEqual("single-process run failed" in result.stdout, runs == 3)
                    # No failing test is named in that output, so the end of the log is shown instead.
                    self.assertEqual("    | Test run with" in result.stdout, runs == 3)


if __name__ == "__main__":
    unittest.main()
