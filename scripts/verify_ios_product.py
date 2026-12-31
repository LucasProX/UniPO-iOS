"""Verify an Xcode-built UniPO simulator .app without launching it or contacting a service."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
from textwrap import dedent
from xml.parsers.expat import ExpatError


LOOPBACK = "http://127.0.0.1:1/api/v1"
TARGETS = {
    "guest": ("UniPOGuestHost", "com.unipo.uitests.guest", LOOPBACK),
    "debug": ("UniPO", "com.unipo.app", LOOPBACK),
    "release": ("UniPO", "com.unipo.app", "https://unipo.example.org/api/v1"),
}
RESOURCES = {
    "StudyGuides.json": ("topics", list),
    "StudyTracks.json": ("tracks", list),
    "GuideChecks.json": ("topics", dict),
}


def _file(folder, name):
    path = folder / name
    if path.is_symlink() or not path.is_file() or not path.stat().st_size:
        raise ValueError(f"Missing, linked or empty file: {name}")
    return path


def _plist(app, name):
    try:
        value = plistlib.loads(_file(app, name).read_bytes())
    except (plistlib.InvalidFileException, ExpatError, ValueError, OverflowError) as exc:
        raise ValueError(f"Cannot read {name}") from exc
    if not isinstance(value, dict):
        raise ValueError(f"Expected a dictionary in {name}")
    return value


def _section(lines, key):
    # Narrowly read the project's indented XcodeGen mappings. Each descent
    # stops at the next sibling, even for the final target before "schemes".
    starts = [i for i, line in enumerate(lines) if line.startswith(key + ":")]
    if len(starts) != 1 or lines[starts[0]] != key + ":":
        raise ValueError(f"Expected exactly one {key} mapping in project.yml")
    start = starts[0] + 1
    end = next((i for i in range(start, len(lines)) if not lines[i].startswith(" ")), len(lines))
    return dedent("\n".join(lines[start:end])).splitlines()


def _declaration(project, name):
    # Both applications happen to use the same version today. Never look up
    # a missing value in the other application, a test target or a script.
    spec = _file(project, "project.yml").read_text(encoding="utf-8-sig")
    lines = [re.sub(r"\s+#.*$", "", line).rstrip() for line in spec.splitlines()
             if line.strip() and not line.lstrip().startswith("#")]
    for section in ("targets", name, "settings", "base"):
        lines = _section(lines, section)

    def literal(key, pattern):
        values = [line.split(":", 1)[1].strip() for line in lines if line.startswith(key + ":")]
        if len(values) == 1:
            value = values[0]
            if len(value) >= 2 and value[0] in "\"'" and value[0] == value[-1]:
                value = value[1:-1]
            if re.fullmatch(pattern, value):
                return value
        raise ValueError(f"Expected one literal {name}.{key} in project.yml")

    return (literal("PRODUCT_BUNDLE_IDENTIFIER", r"[A-Za-z0-9.-]+"),
            literal("MARKETING_VERSION", r"[0-9]+(?:\.[0-9]+){0,2}"),
            literal("CURRENT_PROJECT_VERSION", r"[0-9]+(?:\.[0-9]+){0,2}"))


def _privacy(app):
    entries = _plist(app, "PrivacyInfo.xcprivacy").get("NSPrivacyAccessedAPITypes")
    if not isinstance(entries, list):
        raise ValueError("Missing NSPrivacyAccessedAPITypes")
    reasons = {}
    for item in entries:
        if not isinstance(item, dict):
            raise ValueError("Invalid privacy manifest entry")
        category = item.get("NSPrivacyAccessedAPIType")
        codes = item.get("NSPrivacyAccessedAPITypeReasons")
        if not isinstance(category, str) or category in reasons or not isinstance(codes, list):
            raise ValueError("Invalid or duplicate privacy reason category")
        reasons[category] = codes
    for category, code in (("UserDefaults", "CA92.1"), ("FileTimestamp", "C617.1")):
        if code not in reasons.get("NSPrivacyAccessedAPICategory" + category, []):
            raise ValueError(f"Missing privacy reason for {category}")


def check_navigation_design(info: dict) -> None:
    # The flag can also be injected via generated build settings after staging.
    # Only an absent key or an actual Boolean false allows the current design.
    if info.get("UIDesignRequiresCompatibility", False) is not False:
        raise ValueError("Legacy navigation design or invalid compatibility setting")


def verify_product(app: Path, project: Path, *, target: str) -> dict:
    """Return a JSON-safe receipt for an isolated simulator build, or raise ValueError."""
    if target not in TARGETS:
        raise ValueError("Expected guest, debug or release")
    if app.suffix != ".app" or app.is_symlink() or not app.is_dir():
        raise ValueError("Expected a simulator .app directory")
    name, bundle, url = TARGETS[target]
    declared, version, build = _declaration(project, name)
    if declared != bundle:
        raise ValueError(f"Unexpected {name}.PRODUCT_BUNDLE_IDENTIFIER in project.yml")

    info = _plist(app, "Info.plist")
    check_navigation_design(info)
    expected = {
        "CFBundleIdentifier": bundle,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "CFBundlePackageType": "APPL",
        "CFBundleExecutable": name,
        "CFBundleSupportedPlatforms": ["iPhoneSimulator"],
        "DTPlatformName": "iphonesimulator",
        "API_BASE_URL": url,
    }
    for key, value in expected.items():
        if info.get(key) != value:
            # Never echo a misconfigured URL or other untrusted plist values into CI logs.
            raise ValueError(f"{target} Info.plist failed verification for {key}")
    if target == "release" and "NSAppTransportSecurity" in info:
        raise ValueError("Release product contains NSAppTransportSecurity overrides")
    if target != "guest":
        _privacy(app)
    _file(app, name)
    _file(app, "Assets.car")
    digests = {}
    for filename, (key, kind) in RESOURCES.items():
        data = _file(app, filename).read_bytes()
        if data != _file(project / "UniPO/Resources", filename).read_bytes():
            raise ValueError(f"Bundled {filename} differs from project resources")
        try:
            content = json.loads(data)
        except ValueError as exc:
            raise ValueError(f"Invalid JSON in {filename}") from exc
        if not isinstance(content, dict) or not isinstance(content.get(key), kind) or not content[key]:
            raise ValueError(f"Missing or empty {key} in {filename}")
        digests[filename] = hashlib.sha256(data).hexdigest()
    return {"target": target, "bundleId": bundle, "version": version, "build": build,
            "platform": info["DTPlatformName"], "apiBaseURL": url, "resourceSHA256": digests}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=TARGETS, required=True)
    parser.add_argument("--project", type=Path, required=True, help="Directory containing project.yml")
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    try:
        receipt = verify_product(args.app, args.project, target=args.target)
    except (OSError, ValueError) as error:
        parser.exit(1, f"iOS product verification failed. {error}\n")
    print(json.dumps(receipt, sort_keys=True))
