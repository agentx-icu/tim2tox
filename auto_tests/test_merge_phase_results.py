"""Check that the exhaustive phase report rejects incomplete evidence."""

import os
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
        for name in (self.script.name, "run_tests_ordered.sh", "bundle_attribution.sh"):
            shutil.copyfile(Path(__file__).with_name(name), self.root / name)
        self.reports = self.root / "merged_results"
        self.reports.mkdir()
        for phase in range(1, 15):
            (self.reports / f"phase{phase}_summary.txt").write_text(VALID)

    def merge(self):
        return subprocess.run(
            ["bash", str(self.script)], capture_output=True, encoding="utf-8", timeout=20,
        )

    def test_complete_reports_merge(self):
        result = self.merge()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Total Tests: 28", result.stdout)

    def run_phases(self, *phases, **env):
        return subprocess.run(
            ["bash", str(self.root / "run_tests_ordered.sh"), "--merge-output", *phases],
            env={
                **os.environ,
                "TIM2TOX_TEST_LIBRARY": str(self.root / "missing-library"),
                "SKIP_PHASES": "",
                **env,
            },
            capture_output=True, encoding="utf-8", timeout=20,
        )

    def run_successful_phases(self, *phases):
        native_library = self.root / "native-library"
        native_library.touch()
        binaries = self.root / "bin"
        binaries.mkdir()
        flutter = binaries / "flutter"
        flutter.write_text(
            "#!/bin/bash\n"
            "case \"$*\" in\n"
            "  'pub get') exit 0 ;;\n"
            "  'test --reporter expanded '*)\n"
            "    echo '00:00 +0: synthetic case'\n"
            "    echo '00:01 +1: All tests passed!' ;;\n"
            "  *) exit 65 ;;\n"
            "esac\n"
        )
        timeout = binaries / "timeout"
        timeout.write_text('#!/bin/bash\nshift\nexec "$@"\n')
        for executable in (flutter, timeout):
            executable.chmod(0o755)
        return self.run_phases(
            *phases,
            TIM2TOX_TEST_LIBRARY=str(native_library),
            PATH=str(binaries) + os.pathsep + os.environ.get("PATH", os.defpath),
            ASSERTION_GUARD="0",
            BUNDLE="0",
            PARALLEL_WORKERS="1",
            RETRY_COUNT="0",
            TEST_INTER_DELAY="0",
        )

    def assert_missing_phase(self, phase):
        merged = self.merge()
        self.assertNotEqual(merged.returncode, 0, merged.stdout)
        self.assertIn(f"Missing phase summaries: {phase}", merged.stderr)

    def test_failed_phase_restart_invalidates_its_old_success(self):
        result = self.run_phases("7")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("TIM2TOX_TEST_LIBRARY is missing", result.stderr)
        self.assert_missing_phase(7)

    def test_invalid_skip_configuration_invalidates_requested_merge_slot(self):
        for skip, message in (
            ("7", "No phase selected (after applying SKIP_PHASES)"),
            ("NONEXISTENT", "Unknown phase selector in SKIP_PHASES"),
        ):
            with self.subTest(skip=skip):
                requested_summary = self.reports / "phase7_summary.txt"
                requested_log = self.reports / "phase7_results.log"
                requested_summary.write_text(VALID)
                requested_log.write_text("previous phase 7 log")
                other_summary = self.reports / "phase8_summary.txt"
                other_log = self.reports / "phase8_results.log"
                other_log.write_text("previous phase 8 log")

                result = self.run_phases("7", SKIP_PHASES=skip)

                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn(message, result.stdout)
                self.assertFalse(requested_summary.exists())
                self.assertFalse(requested_log.exists())
                self.assertEqual(other_summary.read_text(), VALID)
                self.assertEqual(other_log.read_text(), "previous phase 8 log")
                self.assert_missing_phase(7)

    def test_successful_single_phase_publishes_new_report(self):
        result = self.run_successful_phases("7")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        summary = self.reports / "phase7_summary.txt"
        log = self.reports / "phase7_results.log"
        self.assertIn("Passed: 3", summary.read_text(encoding="utf-8"))
        self.assertIn("synthetic case", log.read_text(encoding="utf-8"))
        self.assertFalse(list(self.reports.glob("*.tmp.*")))

        merged = self.merge()
        self.assertEqual(merged.returncode, 0, merged.stderr)
        self.assertIn("Total Tests: 29", merged.stdout)

    def test_multiple_phases_use_timestamped_output_and_keep_merge_reports(self):
        for phase in (7, 8):
            (self.reports / f"phase{phase}_results.log").write_text(f"previous phase {phase} log")
        previous_reports = {report.name: report.read_bytes() for report in self.reports.iterdir()}

        result = self.run_successful_phases("7", "8")

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Falling back to timestamped output", result.stdout)
        summary, = self.root.glob("test_summary_*.txt")
        log, = self.root.glob("test_results_*.log")
        self.assertIn("Passed: 6", summary.read_text(encoding="utf-8"))
        self.assertIn("synthetic case", log.read_text(encoding="utf-8"))
        self.assertEqual(
            {report.name: report.read_bytes() for report in self.reports.iterdir()},
            previous_reports,
        )

    def test_multiple_phases_filtered_to_one_target_only_remaining_merge_slot(self):
        result = self.run_phases("7", "8", SKIP_PHASES="8")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("TIM2TOX_TEST_LIBRARY is missing", result.stderr)
        self.assertEqual((self.reports / "phase8_summary.txt").read_text(), VALID)
        self.assert_missing_phase(7)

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
