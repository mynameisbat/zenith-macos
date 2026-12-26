"""End-to-end contract for the isolated macOS acceptance run."""
import collections
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


class PhotoUATTests(unittest.TestCase):
    def test_restoration(self):
        result = subprocess.run(["bash", "scripts/test_photo_uat.sh"], text=True,
                                stdout=subprocess.PIPE, check=True)
        folder = Path(result.stdout.strip().splitlines()[-1]).resolve()
        self.assertEqual(folder.parent, Path(tempfile.gettempdir()).resolve())
        files = list((folder / "input").iterdir())
        self.assertEqual(len(files), 1000)
        self.assertFalse(list((folder / "recovery").iterdir()))
        manifest = json.loads((folder / "before.json").read_text())
        actual = {f.name: hashlib.sha256(f.read_bytes()).hexdigest() for f in files}
        self.assertEqual(actual, manifest)
        counts = collections.Counter(actual.values())
        self.assertEqual(collections.Counter(counts.values()), {1: 500, 2: 200, 10: 10})
        self.assertEqual(json.loads((folder / "result.json").read_text()), {
            "groups": 210, "cancelledMoves": 0, "moved": 290, "restored": 290,
            "survivors": 710, "wrongTargets": 0, "missingKeepers": 0})
        print("Verified fixture:", folder)

    def test_reject_destination(self):
        with tempfile.TemporaryDirectory() as existing:
            marker = Path(existing) / "input"
            marker.write_text("keep")
            result = subprocess.run(["bash", "scripts/test_photo_uat.sh", existing])
            self.assertEqual(result.returncode, 2)
            self.assertEqual(marker.read_text(), "keep")
            self.assertEqual(list(Path(existing).iterdir()), [marker])


if __name__ == "__main__":
    unittest.main()
