"""Build and symbol pairing. Only local compiler output and temporary fixtures."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class SymbolTests(unittest.TestCase):
    def test_bundle_preserves_last_good_app(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "scripts").mkdir()
            for script in ("bundle_app.sh", "verify_deployment_target.sh"):
                shutil.copy2(Path("scripts") / script, root / "scripts")
            (root / "Config").mkdir()
            shutil.copy2("Config/Info.plist", root / "Config")
            (root / "scripts/verify_deployment_target.sh").write_text("#!/bin/bash\nexit 0\n")
            release = root / ".build/release"
            release.mkdir(parents=True)
            binary = release / "Zenith"
            binary.write_text('#!/bin/bash\necho "Zenith 3.1.0"\n')
            binary.chmod(0o700)
            (release / "libZenithNowPlayingAdapter.dylib").touch()
            (root / "AppIcon.icns").touch()
            (root / "Localization/en.lproj").mkdir(parents=True)
            version = root / "Sources/ZenithFoundation/Configuration/ZenithVersion.swift"
            version.parent.mkdir(parents=True)
            version.write_text('let current = "3.2.0"\nlet build = "10"\n')
            result = subprocess.run(["bash", "scripts/bundle_app.sh", "--verify"], cwd=root,
                                    env=dict(os.environ, TMPDIR=tmp), text=True, capture_output=True)
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn("version mismatch", result.stderr)

            # A stale product must not replace the last usable local app.
            previous = root / "Zenith.app"
            previous.mkdir()
            (previous / "marker").write_text("previous")
            compiler = root / "swift"
            compiler.write_text("#!/bin/bash\nexit 0\n")
            compiler.chmod(0o700)
            (root / "scripts/sign_app.sh").write_text("#!/bin/bash\nexit 1\n")
            (root / "scripts/sign_app.sh").chmod(0o700)
            result = subprocess.run(["bash", "scripts/bundle_app.sh"], cwd=root, text=True, capture_output=True,
                                    env=dict(os.environ, TMPDIR=tmp, PATH=tmp+":"+os.environ["PATH"]))
            self.assertNotEqual(result.returncode, 0)
            self.assertTrue((previous / "marker").exists())

            # Even a correctly versioned executable can fail signing.
            binary.write_text('#!/bin/bash\necho "Zenith 3.2.0"\n')
            result = subprocess.run(["bash", "scripts/bundle_app.sh"], cwd=root, text=True, capture_output=True,
                                    env=dict(os.environ, TMPDIR=tmp, PATH=tmp+":"+os.environ["PATH"]))
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Stamping version 3.2.0", result.stdout)
            self.assertTrue((previous / "marker").exists())
            self.assertFalse(list((root / ".build").glob("zenith-bundle.*")))

            # Exercise rollback and success without registering a fixture with LaunchServices.
            bundler = root / "scripts/bundle_app.sh"
            lines = bundler.read_text().splitlines()
            bundler.write_text("\n".join(line for line in lines if "/lsregister " not in line) + "\n")
            (root / "scripts/sign_app.sh").write_text("#!/bin/bash\nexit 0\n")
            mover = root / "mv"
            mover.write_text("""#!/bin/bash
if [[ "$1" == */zenith-bundle.*/Zenith.app ]]; then exit 2; fi
exec /bin/mv "$@"
""")
            mover.chmod(0o700)
            def build():
                return subprocess.run(["bash", "scripts/bundle_app.sh"], cwd=root, text=True,
                                      capture_output=True, timeout=15,
                                      env=dict(os.environ, TMPDIR=tmp, PATH=tmp+":"+os.environ["PATH"]))
            result = build()
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual((previous / "marker").read_text(), "previous")
            mover.unlink()
            result = build()
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((previous / "Contents/MacOS/Zenith").is_file())
            self.assertFalse((previous / "marker").exists())
            self.assertFalse(list((root / ".build").glob("zenith-bundle.*")))

    def test_matching_architectures_and_uuids(self):
        import sys
        sys.path.insert(0, str(Path("scripts").resolve()))
        from verify_release_symbols import matching
        arm = "UUID: 01234567-89AB-CDEF-0123-456789ABCDEF (arm64) /tmp/Zenith"
        intel = arm.replace("arm64", "x86_64").replace("01234567", "BBBBBBBB")
        self.assertTrue(matching(arm, arm + ".dSYM"))
        self.assertTrue(matching(arm+"\n"+intel, intel+"\n"+arm))
        for other in ["", "malformed", intel, arm+"\n"+intel, arm+"\n"+arm, arm.replace("01234567", "00000000")]:
            self.assertFalse(matching(arm, other))
        self.assertFalse(matching("", ""))


if __name__ == "__main__":
    unittest.main()
