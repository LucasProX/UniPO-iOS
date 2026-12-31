"""Offline guards for recording a disposable, synthetic campus session."""
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import ios_motion as motion  # noqa: E402


class MovieTests(unittest.TestCase):
    def test_accept_only_a_finished_motion_test(self):
        test = "Test Case '-[UniPOUITests.TrialMotionTests testCampusMotion]' passed (21.312 seconds)."
        marker = "\n** TEST SUCCEEDED **\n"
        motion.check_result(test + marker)
        motion.check_result(test + "\n** TEST EXECUTE SUCCEEDED **\n")
        for value in (test, marker, test + "\n** TEST EXECUTE FAILED **", test.replace("passed", "failed") + marker,
                      test.replace("MotionTests", "JourneyTests") + marker,
                      test.replace("testCampusMotion", "testPersonalCampusJourney") + marker):
            with self.subTest(value=value), self.assertRaises(ValueError):
                motion.check_result(value)

    @patch.object(motion.subprocess, "Popen")
    def test_existing_file_or_non_device_selector_rejected(self, start):
        with tempfile.TemporaryDirectory() as temp:
            file = Path(temp) / "movie.mp4"
            for generic in ("booted", "all", "iPhone 17", "", "../other"):
                with self.subTest(generic=generic), self.assertRaises(ValueError), motion.record(generic, file):
                    pass
            file.write_bytes(b"preserve")
            with self.assertRaises(ValueError), motion.record("12345678-abcd-1234-abcd-123456789abc", file):
                pass
            self.assertEqual(file.read_bytes(), b"preserve")
            start.assert_not_called()

    @patch.object(motion.time, "sleep")
    @patch.object(motion.subprocess, "Popen")
    def test_capture_closes_even_on_test_failure(self, start, _):
        process = start.return_value
        process.poll.return_value = None
        with tempfile.TemporaryDirectory() as temp:
            file = Path(temp) / "raw.mp4"
            device = "12345678-abcd-1234-abcd-123456789abc"
            with self.assertRaisesRegex(RuntimeError, "failed"), motion.record(device, file):
                raise RuntimeError("failed")
            start.assert_called_once_with(["xcrun", "simctl", "io", device, "recordVideo",
                                           "--codec=h264", str(file)], stdin=subprocess.DEVNULL)
            process.send_signal.assert_called_once_with(signal.SIGINT)
            process.wait.assert_called_once()


if __name__ == "__main__":
    unittest.main()
