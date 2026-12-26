"""No disk mounts, real signing, uploads or system app replacements."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))
from package_photo_release import package


class PackageTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)
        self.app = self.folder / "Zenith.app"
        self.app.mkdir()
        (self.app / "sample").write_bytes(b"reviewed")
        self.out = self.folder / "Zenith-3.2.0.dmg"
        self.report = dict(status="READY_FOR_REVIEW", version="3.2.0", blockers=[])
        self.commands = []

    def command(self, args, **kwargs):
        self.commands.append(args)
        if "photo_release_check.py" in str(args[2]):
            staged = Path(args[3])
            self.assertNotEqual(staged, self.app)
            self.assertEqual((staged / "sample").read_bytes(), b"reviewed")
            return subprocess.CompletedProcess(args, 0, json.dumps(self.report))
        self.assertEqual(args[0], "/usr/bin/hdiutil")
        if args[1] == "create":
            self.assertEqual((Path(args[args.index("-srcfolder")+1]) / "Applications").readlink(),
                             Path("/Applications"))
            Path(args[-1]).write_bytes(b"fixture")
        else:
            self.assertEqual(args[1], "verify")
        return subprocess.CompletedProcess(args, 0)

    def build(self):
        with patch("package_photo_release.subprocess.run", side_effect=self.command):
            return package(self.app, self.folder, self.folder/"proof", self.folder/"run", self.folder/"list")

    def test_uses_staged_reviewed_bundle_once(self):
        self.assertEqual(self.build(), self.out)
        self.assertEqual(self.out.read_bytes(), b"fixture")
        self.assertEqual(len(self.commands), 3)
        with self.assertRaises(FileExistsError):
            self.build()
        self.assertEqual(self.out.read_bytes(), b"fixture")

    def test_rejects_partial_or_malformed_preflight(self):
        for invalid in [dict(status="BLOCKED"), dict(blockers=["D08"]), dict(version="../../bad")]:
            self.report.update(invalid)
            with self.assertRaises(ValueError):
                self.build()
            self.report.update(status="READY_FOR_REVIEW", version="3.2.0", blockers=[])
        self.assertFalse(self.out.exists())
        self.assertEqual(len(self.commands), 3)

    def test_verify_failure_leaves_no_package(self):
        original = self.command
        def fail_verify(args, **kwargs):
            if args[1] == "verify":
                raise subprocess.CalledProcessError(1, args)
            return original(args, **kwargs)
        self.command = fail_verify
        with self.assertRaises(subprocess.CalledProcessError):
            self.build()
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()
