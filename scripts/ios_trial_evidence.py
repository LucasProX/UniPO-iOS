"""Test the actual personal Debug app on a fresh simulator, then export named UI captures."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

if __package__:
    from .export_guest_screenshots import _allowed_method, checked_image
    from .ios_personal import ROOT, product, require, stage
else:
    from export_guest_screenshots import _allowed_method, checked_image
    from ios_personal import ROOT, product, require, stage

CAPTURE_NAME = re.compile(r"(?<![a-z0-9])trial-\d{2}-[a-z]+(?:-[a-z]+)*(?![a-z0-9-])")

PHOTOS = ("trial-01-home.png", "trial-02-profile.png", "trial-03-identities.png",
          "trial-04-reviewer.png", "trial-05-letters.png", "trial-06-leader.png",
          "trial-07-club.png", "trial-08-service.png", "trial-09-timetable.png", "trial-10-dark.png",
          "trial-11-post.png", "trial-12-market.png", "trial-13-product.png", "trial-14-circles.png",
          "trial-15-tools.png", "trial-16-course.png", "trial-17-weeks.png", "trial-18-edit.png",
          "trial-19-explore.png", "trial-20-inbox.png", "trial-21-direct.png", "trial-22-group.png",
          "trial-23-identities-dark.png", "trial-24-letters-dark.png",
          "trial-25-moments.png", "trial-26-room-dark.png", "trial-27-publish.png", "trial-28-options.png",
          "trial-29-letter-wall.png",
          "trial-30-group-info.png", "trial-31-members.png", "trial-32-files.png",
          "trial-33-file-preview.png", "trial-34-group-notice.png", "trial-35-inbox-search.png",
          "trial-36-direct-search.png", "trial-37-circle.png", "trial-38-discussion.png",
          "trial-39-resources.png", "trial-40-resource-preview.png", "trial-41-letter.png",
          "trial-42-seller.png", "trial-43-market-chat.png", "trial-44-favorites.png",
          "trial-45-course-edit.png", "trial-46-course-day.png", "trial-47-roster.png",
          "trial-48-team.png", "trial-49-settings.png", "trial-50-subscriptions.png",
          "trial-51-passport.png", "trial-52-display.png", "trial-53-collection.png",
          "trial-54-history.png", "trial-55-notices.png", "trial-56-notice-detail.png",
          "trial-57-growth.png", "trial-58-grades.png", "trial-59-tools-privacy.png",
          "trial-60-publish-help.png", "trial-61-publish-dark.png", "trial-62-settings-dark.png",
          "trial-63-study-route.png", "trial-64-pin.png",
          "trial-65-write-post.png", "trial-66-write-letter.png", "trial-67-write-sale.png",
          "trial-68-lost.png", "trial-69-search.png", "trial-70-market-rows.png",
          "trial-71-time-wheel.png", "trial-72-file-info.png", "trial-73-inbox-actions.png",
          "trial-74-attachment.png", "trial-75-trajectory.png", "trial-76-tool-menu.png",
          "trial-77-draft-confirmation.png", "trial-78-tools-folded.png", "trial-79-receipt.png",
          "trial-80-poll-balance.png", "trial-81-filter-counts.png", "trial-82-inventory.png",
          "trial-83-profile-qr.png", "trial-84-chat-keyboard.png", "trial-85-group-mention.png",
          "trial-86-duty-letter.png", "trial-87-time-wheel.png", "trial-88-poll-editor.png",
          "trial-89-report-form.png", "trial-90-lost-editor.png", "trial-91-dish-editor.png",
          "trial-92-story-editor.png", "trial-93-school-words.png", "trial-94-reports.png",
          "trial-95-review-post.png", "trial-96-review-actions.png", "trial-97-anonymous-editor.png",
          "trial-98-letter-receipt.png", "trial-99-review-history.png")


def confirmed_journey(lines: list[str]) -> str:
    """Require this exact XCTest method and the completion of the same xcodebuild test."""
    method = "Test Case '-[UniPOUITests.TrialJourneyTests testPersonalCampusJourney]'"
    complete = re.compile(re.escape(method) + r" passed \([0-9]+(?:\.[0-9]+)? seconds?\)\.")
    ended = []
    markers = []
    for index, raw in enumerate(lines):
        line = raw.strip()
        if line.startswith(method + " ") and line != method + " started.":
            ended.append((index, line))
        if line.startswith("** TEST ") and line.endswith(" **"):
            markers.append((index, line))
    require(len(ended) == 1 and complete.fullmatch(ended[0][1])
            and len(markers) == 1 and markers[0][1] == "** TEST SUCCEEDED **"
            and ended[0][0] < markers[0][0], "Unconfirmed personal campus UI test result")
    return ended[0][1]


def validate(folder: Path) -> dict[str, str]:
    from PIL import Image
    require(folder.is_dir() and not folder.is_symlink() and {item.name for item in folder.iterdir()} == set(PHOTOS),
            "Unexpected personal screenshot set")
    seen = set()
    size = None
    hashes = {}
    for name in PHOTOS:
        image = checked_image(folder, name)
        require(0 < image.stat().st_size <= 18 * 1024 * 1024, "Oversized screenshot")
        with Image.open(image) as frame:
            require(frame.format == "PNG" and getattr(frame, "n_frames", 1) == 1
                    and 1170 <= frame.width <= 1600 and 2532 <= frame.height <= 3400, "Invalid iPhone image geometry")
            frame.verify()
        with Image.open(image) as frame:
            require(size is None or size == frame.size, "Screenshots came from different display sizes")
            size = frame.size
            rgb = frame.convert("RGB")
            low, high = rgb.convert("L").getextrema()
            require(high - low >= 20, "Blank screenshot")
            fingerprint = hashlib.sha256(rgb.tobytes()).digest()
            require(fingerprint not in seen, "Repeated screenshots")
            seen.add(fingerprint)
        hashes[name] = hashlib.sha256(image.read_bytes()).hexdigest()
    return hashes


def collect(folder: Path, output: Path):
    index = folder / "manifest.json"
    require(not folder.is_symlink() and index.is_file() and not index.is_symlink(), "Invalid screenshot manifest")
    tests = json.loads(index.read_text(encoding="utf-8"))
    require(isinstance(tests, list), "Invalid attachments")
    found = {}
    for test in tests:
        if not isinstance(test, dict) or _allowed_method(test, "TrialJourneyTests") != "testPersonalCampusJourney":
            continue
        for item in test.get("attachments", []):
            if not isinstance(item, dict) or item.get("isAssociatedWithFailure"):
                continue
            names = set()
            for key in ("suggestedHumanReadableName", "name", "exportedFileName"):
                raw = item.get(key) or ""
                require(isinstance(raw, str), "Invalid attachment name")
                names.update(CAPTURE_NAME.findall(raw))
            if not names:
                continue
            require(len(names) == 1, "Conflicting attachment names")
            filename = names.pop() + ".png"
            require(filename in PHOTOS and filename not in found, "Unknown or repeated capture")
            found[filename] = checked_image(folder, item.get("exportedFileName"))
    require(found.keys() == set(PHOTOS), "Missing UI captures: " + str(sorted(set(PHOTOS) - found.keys())))
    output.mkdir()
    for name, source in found.items():
        shutil.copyfile(source, output / name)
    return validate(output)


def progress(lines):
    # The live log is public. Only relay fixed stage names and known screenshot
    # IDs, never raw XCTest elements, launch arguments, paths or build settings.
    for raw in reversed(lines):
        tag = re.fullmatch(r"UniPO-Journey-Capture (trial-\d{2}-[a-z-]+)", raw.strip())
        if tag and tag[1] + ".png" in PHOTOS:
            return tag[1]
        if "testPersonalCampusJourney]' started." in raw:
            return "interaction"
        if raw.startswith(("CodeSign ", "Ld ", "GenerateDSYMFile ")):
            return "link"
        if raw.startswith(("SwiftCompile ", "SwiftDriver ", "SwiftEmitModule ")):
            return "compile"
    return "prepare"


def boot_for_journey(created: str):
    """Wait for only the simulator verified by fresh_iphone, before any XCTest launch."""
    require(re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", created),
            "Expected a dedicated simulator UDID")
    # Cold starts on hosted Macs can already take three minutes. Keep the boot
    # deadline separate from XCTest timeouts and never retry an app interaction.
    timeout = 6 * 60
    start = time.monotonic()
    print("UniPO-Trial-Boot starting", flush=True)
    try:
        subprocess.run(["xcrun", "simctl", "bootstatus", created, "-b"],
                       check=True, timeout=timeout, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        raise TimeoutError(f"Simulator boot exceeded {timeout}s before XCTest launch") from None
    except subprocess.CalledProcessError as exc:
        raise RuntimeError(f"Simulator boot failed before XCTest launch (exit {exc.returncode})") from None
    print(f"UniPO-Trial-Boot ready in {time.monotonic() - start:.1f}s", flush=True)


def run_journey(command, project, log, *, timeout=39 * 60):
    start = time.monotonic()
    with log.open("xb") as stream, subprocess.Popen(
            command, cwd=project, stdout=stream, stderr=subprocess.STDOUT) as child:
        try:
            while child.poll() is None:
                try:
                    child.wait(timeout=45)
                except subprocess.TimeoutExpired:
                    elapsed = int(time.monotonic() - start)
                    stage = progress(log.read_text(encoding="utf-8", errors="replace").splitlines())
                    print(f"UniPO-Journey-Progress {elapsed}s {stage}", flush=True)
                    if elapsed >= timeout:
                        raise TimeoutError(f"Simulator test timeout at {stage}")
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
        return subprocess.CompletedProcess(command, child.returncode)


def navigation_sdk(app: Path) -> str:
    """Check the exact main app produced by this simulator run, before accepting its screenshots."""
    require(app.is_dir() and not app.is_symlink(), "Missing personal simulator app")
    info = product._plist(app, "Info.plist")
    product.check_navigation_design(info)
    sdk = info.get("DTSDKName")
    require(info.get("CFBundleExecutable") == "UniPO"
            and info.get("CFBundleIdentifier") == product.TARGETS["debug"][1]
            and info.get("UNIPO_PERSONAL_CAMPUS") is True
            and info.get("DTPlatformName") == "iphonesimulator"
            and isinstance(sdk, str) and re.fullmatch(r"iphonesimulator(?:2[6-9]|[3-9][0-9])(?:\.[0-9]+)*", sdk),
            "Expected the personal app built with iOS Simulator SDK 26 or newer")
    return sdk


def run(output: Path):
    from capture_ios_samples import fresh_iphone, select_iphone
    require(sys.platform == "darwin" and not output.exists() and not output.is_symlink(),
            "Use a fresh output directory on an Xcode host")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="unipo-journey-", dir=output.parent) as temp:
        path = Path(temp).resolve()
        project = path / "ios"
        stage(ROOT / "ios", project)
        subprocess.run(["swift", "test", "--package-path", str(project / "Packages/UniPOCore"),
                        "--scratch-path", str(path / "CoreBuild")], cwd=project, check=True)
        subprocess.run(["xcodegen", "generate"], cwd=project, check=True)
        runtime, device = select_iphone()
        require(re.search(r"iOS-(2[6-9]|[3-9][0-9])(?:-|$)",runtime), "iOS 26 simulator required for Liquid Glass review")
        print(f"UniPO-Trial-Device {runtime} {device}", flush=True)
        result = path / "Journey.xcresult"
        with fresh_iphone(runtime, device) as created:
            boot_for_journey(created)
            log = path / "simulator.log"
            status = run_journey(["xcodebuild", "test", "-project", "UniPO.xcodeproj", "-scheme", "UniPO",
                            "-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + created,
                            "-derivedDataPath", str(path / "DerivedData"), "-parallel-testing-enabled", "NO",
                            "-only-testing:UniPOUITests/TrialJourneyTests/testPersonalCampusJourney",
                            "-resultBundlePath", str(result), "-disableAutomaticPackageResolution",
                            "-skipPackageUpdates"], project, log)
            details = log.read_text(encoding="utf-8", errors="replace").splitlines()
            if status.returncode:
                # The runner is disposable. Report the failing action and the assertion
                # before removing the .xcresult, without publishing the result archive.
                for line in [s for s in details if re.search(
                        r"^\s*t =|error:|XCTAssert|XCTFail|TrialJourneyTests\.swift:\d+|Test Case .*failed", s)][-55:]:
                    print(line[:480], flush=True)
                if result.is_dir():
                    summary = subprocess.run(["xcrun","xcresulttool","get","test-results","summary",
                                              "--path",str(result)],capture_output=True,text=True)
                    if not summary.returncode:
                        for failure in json.loads(summary.stdout).get("testFailures", [])[:3]:
                            print(str(failure.get("failureText", ""))[:12400], flush=True)
                status.check_returncode()
            print(confirmed_journey(details), flush=True)
            app = path / "DerivedData/Build/Products/Debug-iphonesimulator/UniPO.app"
            print("UniPO-Trial-Navigation", navigation_sdk(app), "UIDesignRequiresCompatibility=off", flush=True)
        folder = path / "attachments"
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments",
                        "--path", str(result), "--output-path", str(folder)], check=True)
        for name, digest in collect(folder, output).items():
            print(f"UniPO-Trial-PNG {digest}  {name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    run(parser.parse_args().output.resolve())
