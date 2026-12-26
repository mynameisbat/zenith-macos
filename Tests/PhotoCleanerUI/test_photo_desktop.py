"""Explicit opt-in test only, never part of SwiftPM headless runs."""
import subprocess
import unittest


class PhotoDesktopTests(unittest.TestCase):
    def test_profile_lifecycle(self):
        result = subprocess.run(["bash", "scripts/test_photo_desktop.sh", "--offscreen", "--profile"],
                                capture_output=True, text=True, timeout=180, check=True)
        print(result.stdout)
        rows = [line.split() for line in result.stdout.splitlines() if line.startswith("released ")]
        self.assertEqual([int(row[1]) for row in rows], list(range(1, 21)))
        self.assertTrue(all(int(row[2]) > 0 for row in rows))
        self.assertIn("PASS offscreen closed=20 released=20 writes=0", result.stdout)

    def test_visible_window(self):
        process = subprocess.run(["bash", "scripts/test_photo_desktop.sh"],
                                 stdout=subprocess.PIPE, text=True)
        self.assertEqual(process.returncode, 0, process.stdout)
        self.assertIn("PASS keyWindow duplicatePreview reviewOnly closed=20 released=20 writes=0", process.stdout)


if __name__ == "__main__":
    unittest.main()
