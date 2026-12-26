"""Offline contracts for the standalone evaluator. No Vision, user photos or SQLite."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest


class EvaluationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.binary = Path(work.name) / "evaluate"
        subprocess.run(["bash", "scripts/evaluate_photo_similarity.sh", "--build", str(cls.binary)], check=True)

    def run_cli(self, *args):
        return subprocess.run([self.binary, *args], stdout=subprocess.PIPE, text=True, timeout=30)

    def test_manifest(self):
        categories = ["similar", "different", "burst", "portrait", "night", "screenshot"]
        ids = [f"{i:064x}" for i in range(401)]
        pairs = [dict(a=ids[0], b=ids[i+1], similar=i < 200, category=categories[i % 6]) for i in range(400)]
        scenes = dict.fromkeys(ids, "test")
        valid = dict(version="1", source="generated", license="fixture", reviewers=["one", "two"],
                     calibrationScenes=["train"], scenes=scenes, pairs=pairs)
        path = self.binary.parent / "fixture.json"
        for field, changes in [
            ("valid", {}), ("whitespace", dict(license="  ")), ("same reviewer", dict(reviewers=["One", " one "])),
            ("overlap", dict(calibrationScenes=[" TEST "])), ("blank scene", dict(scenes=dict.fromkeys(ids, " "))),
            ("hash", dict(scenes={**scenes, "invalid": "test"})), ("counts", dict(pairs=pairs[:-1])),
            ("reverse", dict(pairs=pairs+[dict(pairs[0], a=ids[1], b=ids[0])])),
            ("categories", dict(pairs=[dict(p, category="burst") for p in pairs])),
        ]:
            with self.subTest(field=field):
                path.write_text(json.dumps({**valid, **changes}))
                result = self.run_cli("--validate", path)
                self.assertEqual(result.returncode, 0 if field == "valid" else 1, result.stdout)
                self.assertNotIn(ids[0], result.stdout)
                self.assertNotIn("accepted=true", result.stdout)

    def test_all_scene_pairs(self):
        result = self.run_cli("--pair-check")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("resize=24 different=1104 unique=1128", result.stdout)

    def test_aspect_preserving_fixtures(self):
        result = self.run_cli("--fixture-check")
        self.assertEqual(result.returncode, 0, result.stdout)
        for size in ["192x128", "128x192", "192x108", "108x192"]:
            self.assertIn(size + " pairs=6", result.stdout)
        self.assertIn("PNG=24 JPEG=24", result.stdout)
        self.assertNotIn("accepted=true", result.stdout)

    def test_scoring(self):
        result = self.run_cli("--benchmark")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("synthetic", result.stdout)
        self.assertIn("strict overall TP=100 FP=0 FN=100 TN=200", result.stdout)
        self.assertIn("balanced overall TP=180 FP=5 FN=20 TN=195", result.stdout)
        self.assertIn("wide overall TP=200 FP=30 FN=0 TN=170", result.stdout)
        self.assertIn("candidateMisses=0", result.stdout)
        self.assertNotIn("accepted=true", result.stdout)


if __name__ == "__main__":
    unittest.main()
