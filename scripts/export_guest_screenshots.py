"""Export only the named guest or synthetic campus PNGs from UniPO's XCUITests."""
import argparse
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
from urllib.parse import unquote, urlsplit


# Attachment name -> expected method and output file. Never copy the whole result bundle.
SCREENS = {
    "UniPOGuest01Home": ("testHomeDoorsAndWallReturn", "01-home.png"),
    "UniPOGuest02Wall": ("testHomeDoorsAndWallReturn", "02-wall.png"),
    "UniPOGuest03Activities": ("testActivityAndGuestCampusGate", "03-activities.png"),
    "UniPOGuest04Campus": ("testActivityAndGuestCampusGate", "04-campus.png"),
    "UniPOGuest05Tools": ("testSearchAndCalculateRequiredExamScore", "05-tools.png"),
    "UniPOGuest06Growth": ("testGuestGrowthMapCanBeClosedWithoutLogin", "06-growth.png"),
    "UniPOGuest07GrowthMap": ("testGuestGrowthMapCanBeClosedWithoutLogin", "07-growth-map.png"),
}

SAMPLE_SCREENS = {
    "UniPOSample01Feed": ("testFeed", "01-feed.png"),
    "UniPOSample02Courses": ("testCourses", "02-courses.png"),
    "UniPOSample03Ballot": ("testBallot", "03-ballot.png"),
    "UniPOSample04Guide": ("testGuide", "04-guide.png"),
    "UniPOSample05Room": ("testRoom", "05-room.png"),
    "UniPOSample06Market": ("testMarket", "06-market.png"),
    "UniPOSample07Desks": ("testDesks", "07-desks.png"),
    "UniPOSample08DarkFeed": ("testDarkFeed", "08-feed-dark.png"),
    "UniPOSample09LargeCourses": ("testLargeCourses", "09-courses-large.png"),
}

UI_TARGET = "UniPOUITests"


def _allowed_method(test, owner):
    # A short identifier can omit the target. A URL may also carry project
    # components before the target. Never let one matching field hide another
    # field that identifies a different target, class or method.
    method = None
    for key in ("testIdentifier", "testIdentifierURL"):
        raw = test.get(key)
        if raw is None or raw == "":
            continue
        if not isinstance(raw, str):
            return None
        parsed = urlsplit(raw)
        parts = unquote(parsed.path).lstrip("/").split("/")
        if len(parts) < 2 or parts[-2] not in (owner, UI_TARGET + "." + owner):
            return None
        if len(parts) >= 3 and parts[-3] != UI_TARGET:
            return None
        if parsed.scheme and parsed.scheme != "test":
            return None
        if len(parts) == 2 and parsed.netloc and parsed.netloc != UI_TARGET:
            return None
        match = re.fullmatch(r"(test\w+)(?:\(\))?", parts[-1])
        if not match or (method is not None and match[1] != method):
            return None
        method = match[1]
    return method


def _attachment_marker(attachment):
    markers = set()
    for key in ("suggestedHumanReadableName", "name", "exportedFileName"):
        value = attachment.get(key)
        if value is None:
            continue
        if not isinstance(value, str):
            raise ValueError("Unexpected screenshot name")
        markers.update(label for label in re.findall(r"[A-Za-z0-9]+", value)
                       if label in SCREENS or label in SAMPLE_SCREENS)
    if len(markers) > 1:
        raise ValueError("Ambiguous screenshot name")
    return next(iter(markers), None)


def checked_image(folder, filename):
    if not isinstance(filename, str) or not filename or "/" in filename or "\\" in filename or ":" in filename or filename in {".", ".."}:
        raise ValueError("Unexpected attachment path")
    source = folder / filename
    if source.is_symlink() or not source.is_file():
        raise ValueError("Guest screenshot is not a regular file")
    with source.open("rb") as stream:
        header = stream.read(24)
        if len(header) != 24 or not header.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"):
            raise ValueError("Guest screenshot is not PNG")
        width, height = struct.unpack(">II", header[16:])
        stream.seek(-12, 2)
        if not 0 < width < height or stream.read() != b"\x00\x00\x00\x00IEND\xaeB\x60\x82":
            raise ValueError("Incomplete or non-portrait guest screenshot")
    return source


def collect(folder, output, *, campus=False):
    expected = SAMPLE_SCREENS if campus else SCREENS
    owner = "CampusSampleTests" if campus else "GuestNavigationTests"
    index = folder / "manifest.json"
    if folder.is_symlink() or index.is_symlink() or not index.is_file():
        raise ValueError("Untrusted attachment manifest")
    manifest = json.loads(index.read_text(encoding="utf-8"))
    # Xcode groups attachments by test and may add an extension and timestamp to a custom name.
    if not isinstance(manifest, list):
        raise ValueError("Unknown xcresulttool manifest format")
    selected = {}
    for test in manifest:
        if not isinstance(test, dict) or not isinstance(test.get("attachments", []), list):
            raise ValueError("Unknown test record")
        method = _allowed_method(test, owner)
        if method is None:
            continue
        for attachment in test.get("attachments", []):
            if not isinstance(attachment, dict):
                raise ValueError("Unknown attachment record")
            if attachment.get("isAssociatedWithFailure"):
                continue
            marker = _attachment_marker(attachment)
            if marker not in expected or expected[marker][0] != method:
                continue
            name = expected[marker][1]
            source = checked_image(folder, attachment.get("exportedFileName"))
            if name in selected or source in selected.values():
                raise ValueError("Duplicate screenshot: " + name)
            selected[name] = source
    missing = sorted(name for _, name in expected.values() if name not in selected)
    if missing:
        raise ValueError("Missing screenshots: " + ", ".join(missing))
    # A fresh folder prevents old images or logs from joining this run's artifact.
    output.mkdir(parents=True, exist_ok=False)
    for name, source in selected.items():
        shutil.copyfile(source, output / name)


def export(result, output, *, campus=False):
    if result.suffix != ".xcresult" or result.is_symlink() or not result.is_dir():
        raise ValueError("Expected an Xcode .xcresult bundle")
    with tempfile.TemporaryDirectory(prefix="unipo-xcresult-") as scratch:
        folder = Path(scratch) / "attachments"
        subprocess.run(["xcrun", "xcresulttool", "export", "attachments",
                        "--path", str(result), "--output-path", str(folder)], check=True)
        collect(folder, output, campus=campus)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("result", type=Path)
    parser.add_argument("output", type=Path, help="New folder for the expected PNGs")
    parser.add_argument("--campus", action="store_true", help="Export nine synthetic campus images instead of guest images")
    args = parser.parse_args()
    try:
        export(args.result, args.output, campus=args.campus)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Screenshot export failed: {error}\n")
    print(f"Exported {len(SAMPLE_SCREENS if args.campus else SCREENS)} PNGs to {args.output}")
