"""Record taps in the compiled personal app, on a newly verified iPhone simulator only."""
import argparse
from contextlib import contextmanager
import hashlib
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

if __package__:
    from .ios_personal import ROOT, require, stage
else:
    from ios_personal import ROOT, require, stage


# Recording a complete campus journey also includes installing and launching
# the test runner. Busy macOS hosts can spend minutes on this portion alone.
TEST_TIMEOUT = 480
MAX_MOVIE = 320_000_000


def check_result(log: str) -> None:
    # Do not publish a film made by a skipped or failed run.
    case = r"Test Case .[^\n]*TrialMotionTests[ .]testCampusMotion[^\n]* passed \("
    # test-without-building emits TEST EXECUTE on Xcode 26.6.
    passed = {"** TEST SUCCEEDED **", "** TEST EXECUTE SUCCEEDED **"}
    require(bool(re.search(case, log)) and any(line.strip() in passed for line in log.splitlines()),
            "Unconfirmed motion journey")


def print_actions(log: str | bytes | None) -> None:
    # TimeoutExpired carries raw bytes even when run() is in text mode.
    # Limit diagnostics to the synthetic UI trace. Avoid dumping build settings.
    if isinstance(log, bytes):
        log = log.decode("utf-8", "replace")
    actions = [line[:300] for line in (log or "").splitlines()
               if re.search(r"^\s*t =|^Test Case|error:|\*\* TEST|XCTAssert", line)]
    print("\n".join(actions[-110:]), flush=True)


def run_journey(project: Path, args: list[str]) -> None:
    try:
        test = subprocess.run(["xcodebuild", "test-without-building", *args], cwd=project,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              timeout=TEST_TIMEOUT, encoding="utf-8", errors="replace")
    except subprocess.TimeoutExpired as exc:
        print_actions(exc.stdout)
        raise TimeoutError(f"Simulator interaction exceeded {TEST_TIMEOUT} seconds") from exc
    print_actions(test.stdout)
    test.check_returncode()
    check_result(test.stdout)


@contextmanager
def record(simulator: str, path: Path):
    require(bool(re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", simulator)),
            "Expected the just-created simulator identifier")
    require(not path.exists() and not path.is_symlink(), "Use a new movie file")
    recorder = subprocess.Popen(["xcrun", "simctl", "io", simulator, "recordVideo",
                                 "--codec=h264", str(path)], stdin=subprocess.DEVNULL)
    try:
        time.sleep(1.0)
        require(recorder.poll() is None, "Unable to start iPhone recording")
        yield
        require(recorder.poll() is None, "Recording stopped during the test")
    finally:
        if recorder.poll() is None:
            recorder.send_signal(signal.SIGINT)
        try:
            recorder.wait(timeout=35)
        except subprocess.TimeoutExpired:
            recorder.kill()
            recorder.wait()
            raise


def run(output: Path) -> None:
    from capture_ios_samples import fresh_iphone, select_iphone
    require(sys.platform == "darwin" and not output.exists() and not output.is_symlink(),
            "Use a new output directory on the Xcode host")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="unipo-motion-", dir=output.parent) as temp:
        path = Path(temp).resolve()
        project = path / "ios"
        stage(ROOT / "ios", project)
        # Replace only the temporary UI test. No app sources, credentials,
        # private service data or simulator used by any other test are reused.
        shutil.copyfile(ROOT / "scripts/tests/TrialMotionTests.swift",
                        project / "UniPOUITests/TrialJourneyTests.swift")
        subprocess.run(["xcodegen", "generate"], cwd=project, check=True)
        runtime, device = select_iphone()
        require(re.search(r"iOS-(2[6-9]|[3-9][0-9])(?:-|$)", runtime), "Requires iOS 26 or later")
        print("UniPO-Motion-Device", runtime, device, flush=True)
        movie = path / "UniPO-Motion.mp4"
        with fresh_iphone(runtime, device) as created:
            subprocess.run(["xcrun", "simctl", "bootstatus", created, "-b"], check=True)
            args = ["-project", "UniPO.xcodeproj", "-scheme", "UniPO", "-configuration", "Debug",
                    "-destination", "platform=iOS Simulator,id=" + created,
                    "-derivedDataPath", str(path / "DerivedData"), "-parallel-testing-enabled", "NO",
                    "-only-testing:UniPOUITests/TrialMotionTests/testCampusMotion",
                    "-disableAutomaticPackageResolution", "-skipPackageUpdates"]
            subprocess.run(["xcodebuild", "-quiet", "build-for-testing", *args], cwd=project, check=True)
            with record(created, movie):
                run_journey(project, args)
        require(movie.is_file() and not movie.is_symlink() and 100_000 < movie.stat().st_size < MAX_MOVIE,
                "Missing or oversized simulator movie")
        with movie.open("rb") as f:
            require(f.read(12)[4:8] == b"ftyp", "Invalid simulator movie")
            f.seek(0)
            digest = hashlib.file_digest(f, "sha256").hexdigest()
        output.mkdir()
        movie.rename(output / movie.name)
        print("UniPO-Motion-SHA256", digest, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    run(Path(os.path.abspath(parser.parse_args().output)))
