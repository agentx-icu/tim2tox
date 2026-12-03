"""Check that the exhaustive phase report rejects incomplete evidence."""

import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


VALID = "Total Tests: 2\nPassed: 1\nFailed: 0\nSkipped: 1\n"


class MergePhaseResultsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.script = self.root / "merge_phase_results.sh"
        shutil.copyfile(Path(__file__).with_name(self.script.name), self.script)
        self.reports = self.root / "merged_results"
        self.reports.mkdir()
        for phase in range(1, 15):
            (self.reports / f"phase{phase}_summary.txt").write_text(VALID)

    def merge(self):
        return subprocess.run(
            ["bash", str(self.script)], capture_output=True, text=True, timeout=20,
        )

    def test_complete_reports_merge(self):
        result = self.merge()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Total Tests: 28", result.stdout)

    def test_invalid_reports_do_not_count_as_success(self):
        for malformed in ("", VALID.replace("Skipped: 1", ""),
                          VALID.replace("Total Tests: 2", "Total Tests: 10"),
                          VALID + "Failed: 0\n",
                          VALID.replace("Passed: 1", "Passed: invalid"),
                          "Total Tests: 1\nPassed: 0\nFailed: 0\nSkipped: 1\n"):
            with self.subTest(malformed=malformed):
                (self.reports / "phase7_summary.txt").write_text(malformed)
                result = self.merge()
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn("7", result.stderr)


if __name__ == "__main__":
    unittest.main()
