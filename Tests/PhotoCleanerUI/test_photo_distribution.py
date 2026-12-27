"""Exercise signing orchestration with inert tools and a disposable bundle."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import unittest


class DistributionTests(unittest.TestCase):
    def test_version_advances_from_310(self):
        source = Path("Sources/ZenithFoundation/Configuration/ZenithVersion.swift").read_text()
        version = re.search(r'current = "(\d+\.\d+\.\d+)"', source)[1]
        self.assertGreater(tuple(map(int, version.split("."))), (3, 1, 0))
        self.assertGreater(int(re.search(r'build = "(\d+)"', source)[1]), 9)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.app = root / "Review Build.app"
        contents = self.app / "Contents"
        (contents / "Frameworks").mkdir(parents=True)
        (contents / "MacOS").mkdir()
        (contents / "Frameworks/Adapter.dylib").touch()
        (contents / "MacOS/Zenith").touch()
        (contents / "Info.plist").write_bytes(plistlib.dumps(dict(
            CFBundleIdentifier="com.zenith.workspace", CFBundleExecutable="Zenith")))
        self.log = root / "calls"
        self.script = root / "sign"
        source = Path("scripts/sign_app.sh").read_text()
        for name, body in {
            "codesign": 'echo "$*" >> "$LOG"; exit "$STATUS"',
            "security": 'printf "%s\\n" "$LISTING"',
        }.items():
            fake = root / name
            fake.write_text("#!/bin/bash\n" + body + "\n")
            fake.chmod(0o700)
            source = source.replace("/usr/bin/" + name, str(fake))
        self.script.write_text(source)
        self.identity = "B" * 40
        self.listing = f'1) {self.identity} "Developer ID Application: Demo (TEST123456)"'

    def invoke(self, identity, listing="", mode="--distribution", status=0):
        env = dict(PATH=os.environ["PATH"], LOG=str(self.log), STATUS=str(status),
                   LISTING=listing, ZENITH_SIGN_IDENTITY=identity)
        return subprocess.run(["bash", str(self.script), str(self.app)] + ([mode] if mode else []),
                              env=env, capture_output=True, text=True, timeout=10)

    def test_fail_closed(self):
        for identity, listing in [("-", self.listing), ("", ""), (self.identity, ""),
                                  (self.identity, self.listing.replace("Developer ID Application", "Apple Development")),
                                  (self.identity, self.listing + "\n" + self.listing)]:
            with self.subTest(identity=identity, listing=listing):
                self.assertNotEqual(self.invoke(identity, listing).returncode, 0)
                self.assertFalse(self.log.exists())
        self.assertNotEqual(self.invoke("-", mode="--typo").returncode, 0)
        self.assertFalse(self.log.exists())

    def test_distribution_flags(self):
        result = self.invoke(self.identity, self.listing)
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = [c for c in self.log.read_text().splitlines() if "--force" in c]
        self.assertEqual(len(calls), 2)
        for call in calls:
            self.assertIn("--timestamp ", call)
            self.assertIn("--options runtime", call)
            self.assertIn("--sign " + self.identity, call)

    def test_no_fallback(self):
        self.assertNotEqual(self.invoke(self.identity, self.listing, status=1).returncode, 0)
        self.assertEqual(len(self.log.read_text().splitlines()), 1)

    def test_local_signing_unchanged(self):
        self.assertEqual(self.invoke("-", mode="").returncode, 0)
        self.assertIn("--timestamp=none", self.log.read_text())
        self.assertNotIn("--options runtime", self.log.read_text())


if __name__ == "__main__":
    unittest.main()
