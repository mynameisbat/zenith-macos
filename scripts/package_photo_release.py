"""Stage an already reviewed app and build a local DMG for subsequent signing."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from photo_release_check import version


def package(app, folder, proof, regression, inventory):
    if not app.is_dir() or app.is_symlink() or folder.resolve().is_relative_to(app.resolve()):
        raise ValueError("Use a standalone bundle and a separate output directory")
    with tempfile.TemporaryDirectory(prefix=".zenith-stage-", dir=folder) as tmp:
        work = Path(tmp)
        stage = work / "volume"
        stage.mkdir()
        staged = stage / "Zenith.app"
        shutil.copytree(app, staged, symlinks=True)
        checker = Path(__file__).with_name("photo_release_check.py")
        result = subprocess.run([sys.executable, "-B", str(checker), str(staged), "--proof", str(proof),
                                 "--regression", str(regression), "--inventory", str(inventory)],
                                capture_output=True, text=True, timeout=300)
        report = json.loads(result.stdout)
        if (result.returncode != 0 or not isinstance(report, dict) or
                report.get("status") != "READY_FOR_REVIEW" or report.get("blockers") != [] or
                not version(report.get("version"))):
            raise ValueError("Release blocked. Inspect photo_release_check.py output.")
        output = folder / f"Zenith-{report['version']}.dmg"
        if output.exists() or output.is_symlink():
            raise FileExistsError("Existing release image will not be overwritten")
        (stage / "Applications").symlink_to("/Applications")
        image = work / "candidate.dmg"
        subprocess.run(["/usr/bin/hdiutil", "create", "-fs", "HFS+", "-volname", "Zenith",
                        "-srcfolder", str(stage), "-format", "UDZO", str(image)], check=True)
        subprocess.run(["/usr/bin/hdiutil", "verify", str(image)], check=True)
        os.link(image, output)
        return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("folder", type=Path)
    for field in ("proof", "regression", "inventory"):
        parser.add_argument("--" + field, required=True, type=Path)
    args = parser.parse_args()
    try:
        print(package(**vars(args)))
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        print(f"Packaging stopped. {error}", file=sys.stderr)
        return 1
    print("Local staging only. Sign, notarize and validate the disk image before distribution.")
    print("Minimum macOS: 27.0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
