"""M17 offline regression evidence contracts."""
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from photo_regression import validate, capture


class RegressionEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.run_data = dict(schema=1, cdhash="a"*40, binary="b"*64, after="b"*64,
                             inventory=["Module.One/test()", "Module.Two/test()"],
                             status=0, output=["passed: One (1)", "passed: Two (1)",
                                               "2 suites run, 0 skipped, 2 tests passed in passing suites",
                                               "all suites accounted for"])

    def test_complete(self):
        self.assertEqual(validate(self.run_data, "a"*40), (2, 2))

    def test_wrong_build_or_discovery(self):
        for changes in [dict(after="c"*64), dict(binary=""), dict(status=1), dict(status=False),
                        dict(cdhash="f"*40), dict(inventory=[]), dict(inventory=["bad"]),
                        dict(inventory=self.run_data["inventory"]*2),
                        dict(inventory=self.run_data["inventory"]+["Module.One/more()"])]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                validate(self.run_data | changes, "a"*40)

    def test_partial_or_merged(self):
        lines = self.run_data["output"]
        for bad in [lines*2, lines[1:], lines[:-1], [lines[0]]+lines[2:],
                    [lines[0]]+lines[:1]+lines[2:], ["passed: One (2)"]+lines[1:],
                    ["skipped: One"]+lines[1:], ["FAILED: One"]+lines,
                    lines[:2]+["2 suites run, 1 skipped, 2 tests passed in passing suites", lines[-1]]]:
            with self.assertRaises(ValueError):
                validate(self.run_data | dict(output=bad), "a"*40)

    def test_filtered_runner(self):
        for key in ("ONLY_SUITES", "SKIPPED_SUITES", "EXPECTED_FAILING_SUITES"):
            with self.assertRaises(ValueError):
                capture("a"*40, {key: "One"})

    def test_real_runner_with_disposable_swift(self):
        with tempfile.TemporaryDirectory() as tmp:
            swift = Path(tmp) / "swift"
            swift.write_text("""#!/bin/bash
case "$*" in
    build*) exit 0 ;;
    "test list"*) cat "$HOME/list" ;;
    "test "*)
        if [[ "$DRIFT" == 1 ]]; then echo 'Module.New/test()' >> "$HOME/list"; fi
        echo 'Test run with 1 test in 1 suite passed' ;;
    *) exit 1 ;;
esac
""")
            swift.chmod(0o700)
            (Path(tmp) / "list").write_text("Module.One/test()\n")
            env = dict(HOME=tmp, TMPDIR=tmp, PATH=tmp + ":" + os.environ["PATH"])
            with patch("photo_regression.BINARIES", [swift]):
                self.assertEqual(validate(capture("a"*40, env), "a"*40), (1, 1))
                with self.assertRaisesRegex(ValueError, "inventory changed"):
                    capture("a"*40, env | {"DRIFT": "1"})


if __name__ == "__main__":
    unittest.main()
