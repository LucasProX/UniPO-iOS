"""Build the isolated SwiftUI host on macOS and export its synthetic campus screenshots."""
import argparse
from contextlib import contextmanager
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import uuid

from export_guest_screenshots import SAMPLE_SCREENS, SCREENS, export
from validate_ios_screens import validate_screens
from verify_ios_product import verify_product


IOS = Path(__file__).resolve().parents[1] / "ios"
DEVICE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
PHONE = re.compile(r"com\.apple\.CoreSimulator\.SimDeviceType\.iPhone-[A-Za-z0-9-]+")
RUNTIME = re.compile(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+(?:-\d+)*)")
SCHEME = """schemes:
  CampusSamples:
    build:
      targets:
        UniPOGuestHost: [test]
        UniPOUITests: [test]
    test:
      config: Debug
      targets:
        - UniPOUITests
"""


def command(*argv, cwd=None):
    return subprocess.run(list(argv), cwd=cwd, check=True, text=True, stdout=subprocess.PIPE).stdout.strip()


def available_runtimes():
    available = json.loads(command("xcrun", "simctl", "list", "runtimes", "--json"))["runtimes"]
    usable = []
    for item in available:
        identifier = item.get("identifier", "")
        match = RUNTIME.fullmatch(identifier)
        if item.get("isAvailable") is True and match:
            version = tuple(int(n) for n in match.group(1).split("-"))
            if version[0] >= 17:
                usable.append((version, item))
    if not usable:
        raise ValueError("No installed iOS 17+ simulator runtime is available")
    return sorted(usable, key=lambda pair: pair[0], reverse=True)


def select_iphone(requested=None):
    """Find a compatible device *type*. A clean runner may have no created iPhones."""
    if requested is not None and not PHONE.fullmatch(requested):
        raise ValueError("Expected a simulator iPhone type identifier")
    runtimes = available_runtimes()
    available = json.loads(command("xcrun", "simctl", "list", "devicetypes", "--json"))["devicetypes"]
    phones = {item["identifier"]: item for item in available
              if PHONE.fullmatch(item.get("identifier", "")) and item.get("isAvailable", True) is True}
    for version, runtime in runtimes:
        compatible = runtime.get("supportedDeviceTypes")
        if compatible is not None:
            allowed = {item.get("identifier") if isinstance(item, dict) else item for item in compatible}
        else:
            # Older simctl does not provide the per-runtime list. Use the packed
            # major, minor and patch version bounds of the installed profiles.
            major, minor, patch = (version + (0, 0))[:3]
            number = major * 65536 + minor * 256 + patch
            allowed = {key for key, item in phones.items()
                       if item.get("minRuntimeVersion", -1) <= number <= item.get("maxRuntimeVersion", 0xffffffff)}
        matches = allowed.intersection(phones)
        if requested is not None:
            matches.intersection_update({requested})
        if matches:
            def priority(model):
                suffix = model.split(".iPhone-", 1)[1]
                return (model == DEVICE, suffix.isdigit(), phones[model].get("minRuntimeVersion", 0), model)
            return runtime["identifier"], max(matches, key=priority)
    raise ValueError("No compatible iPhone simulator type installed for an available iOS 17+ runtime")


def check_source(source):
    parent = source
    while parent != IOS.parent:
        if parent.is_symlink() or getattr(parent, "is_junction", lambda: False)():
            raise ValueError("Unexpected source link " + str(parent))
        if parent == parent.parent:
            raise ValueError("Input outside the iOS source tree")
        parent = parent.parent


def copy_source(source, destination, extensions):
    check_source(source)
    if source.is_dir():
        for child in source.iterdir():
            if not child.name.startswith("."):
                copy_source(child, destination / child.name, extensions)
    elif source.is_file() and source.suffix.lower() in extensions:
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    else:
        raise ValueError("Unexpected input to guest build " + str(source))


def stage(project):
    # Keep the user's .xcodeproj, DerivedData and signing configuration untouched.
    # Only the simulator test targets and their exact local inputs enter this workspace.
    check_source(IOS / "project.yml")
    spec = (IOS / "project.yml").read_text(encoding="utf-8")
    head, targets = spec.split("\ntargets:\n", 1)
    host = targets[targets.index("  UniPOGuestHost:\n"):targets.index("\nschemes:\n")]
    if (re.findall(r"^  (\w+):$", host, re.M) != ["UniPOGuestHost", "UniPOUITests"] or
            host.count("SUPPORTED_PLATFORMS: iphonesimulator") != 2 or
            "TEST_TARGET_NAME: UniPOGuestHost" not in host or
            "PRODUCT_BUNDLE_IDENTIFIER: com.unipo.uitests.guest" not in host or
            any(word in head + host for word in ("preBuildScripts", "postBuildScripts", "DEVELOPMENT_TEAM", "://"))):
        raise ValueError("Simulator host definition has changed. Review the test scheme before capturing.")
    project.mkdir()
    (project / "project.yml").write_text(head + "\ntargets:\n" + host + "\n" + SCHEME, encoding="utf-8")
    for package in ("UniPOCore", "UniPOUI", "UniPOFeatures"):
        for part in ("Package.swift", "Sources"):
            relative = Path("Packages") / package / part
            copy_source(IOS / relative, project / relative, {".swift"})
        manifest = project / "Packages" / package / "Package.swift"
        code = manifest.read_text(encoding="utf-8")
        # SwiftPM requires every declared test target to have sources. The
        # isolated UI host does not use the Core test fixtures or their URLs.
        if package == "UniPOCore":
            code = code.replace(',\n        .testTarget(name: "UniPOCoreTests", dependencies: ["UniPOCore"])', "")
        dependencies = re.findall(r'\.package\(\s*path:\s*"([^"]+)"\s*\)', code)
        if (any(token in code for token in (".testTarget", ".plugin", ".binaryTarget", "://")) or
                len(dependencies) != code.count(".package(") or
                not set(dependencies).issubset({"../UniPOCore", "../UniPOUI"})):
            raise ValueError("Review local package inputs before capturing " + package)
        manifest.write_text(code, encoding="utf-8")
    for path in ("UniPOUITests/Host/GuestHost.swift", "UniPOUITests/Host/Info.plist",
                 "UniPOUITests/GuestNavigationTests.swift", "UniPO/UniPO.simulator.entitlements",
                 "UniPO/Resources/StudyGuides.json", "UniPO/Resources/StudyTracks.json",
                 "UniPO/Resources/GuideChecks.json", "UniPO/Resources/Assets.xcassets"):
        types = {".json", ".png", ".jpg", ".svg"} if path.endswith(".xcassets") else {Path(path).suffix}
        copy_source(IOS / path, project / path, types)
    info = plistlib.loads((project / "UniPOUITests/Host/Info.plist").read_bytes())
    if info["API_BASE_URL"] != "http://127.0.0.1:1/api/v1":
        raise ValueError("Expected the isolated loopback guest host")


@contextmanager
def fresh_iphone(runtime, device):
    if not PHONE.fullmatch(device) or not RUNTIME.fullmatch(runtime):
        raise ValueError("Select a simulator type, never an existing device ID")
    name = "UniPO-Sample-" + uuid.uuid4().hex
    created = command("xcrun", "simctl", "create", name, device, runtime)
    # Only the new UDID returned by 'create' can be used as a destination or removed.
    if not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", created):
        raise ValueError("simctl did not return the new simulator UUID")
    devices = json.loads(command("xcrun", "simctl", "list", "devices", "--json"))["devices"]
    owned = [row for row in devices.get(runtime, []) if row.get("udid") == created]
    if len(owned) != 1 or owned[0].get("name") != name or owned[0].get("deviceTypeIdentifier") != device:
        raise ValueError("Unable to verify new simulator. No tests or cleanup attempted for " + name)
    try:
        yield created
    finally:
        # Never address "booted", "all", a shared device name or a user-supplied UUID.
        subprocess.run(["xcrun", "simctl", "shutdown", created], check=False)
        subprocess.run(["xcrun", "simctl", "delete", created], check=True)


def execute(project, scratch, runtime, device, *, include_guest=False):
    result = scratch / "CampusSamples.xcresult"
    with fresh_iphone(runtime, device) as created:
        command("xcodegen", "generate", cwd=project)
        subprocess.run([
            "xcodebuild", "test", "-project", "UniPO.xcodeproj", "-scheme", "CampusSamples",
            "-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + created,
            "-derivedDataPath", str(scratch / "DerivedData"), "-parallel-testing-enabled", "NO",
            "-only-testing:UniPOUITests/CampusSampleTests",
            *(["-only-testing:UniPOUITests/GuestNavigationTests"] if include_guest else []),
            "-resultBundlePath", str(result),
            "-disableAutomaticPackageResolution", "-skipPackageUpdates",
            "UNIPO_API_BASE_URL=http://127.0.0.1:1/api/v1",
        ], cwd=project, check=True)
    return result


def capture(output, device=None, *, include_guest=False):
    if sys.platform != "darwin":
        raise ValueError("Run this command on macOS with Xcode and XcodeGen installed")
    if output.exists() or output.is_symlink():
        raise FileExistsError("Choose a new screenshot folder")
    runtime, device = select_iphone(device)
    with tempfile.TemporaryDirectory(prefix="unipo-campus-") as directory:
        scratch = Path(directory)
        project = scratch / "ios"
        stage(project)
        result = execute(project, scratch, runtime, device, include_guest=include_guest)
        app = scratch / "DerivedData/Build/Products/Debug-iphonesimulator/UniPOGuestHost.app"
        product = verify_product(app, project, target="guest")
        images = scratch / "screens"
        digests = {}
        for campus in ([True, False] if include_guest else [True]):
            collection = SAMPLE_SCREENS if campus else SCREENS
            folder = images / ("campus" if campus else "guest") if include_guest else images
            export(result, folder, campus=campus)
            validate_screens(folder, campus=campus)
            for _, file in collection.values():
                path = folder / file
                digests[path.relative_to(images).as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
        if len(set(digests.values())) != len(digests):
            raise ValueError("Two captures were identical. Verify dark mode and large text.")
        metadata = {"source": "Debug / UniPOGuestHost", "runtime": runtime, "product": product,
                    "scenes": ["synthetic campus", "offline guest"] if include_guest else ["synthetic campus"],
                    "deviceType": device, "xcode": command("xcodebuild", "-version"),
                    "schedule": "2026-11-03T10:20:00+08:00 / Asia/Shanghai / week 9", "sha256": digests}
        (images / "capture.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        shutil.copytree(images, output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New local folder for PNGs and capture.json")
    parser.add_argument("--device-type", help="Installed simctl iPhone type identifier, defaults to preferring iPhone 17")
    parser.add_argument("--include-guest", action="store_true", help="Also capture the seven interactive offline guest views")
    args = parser.parse_args()
    try:
        capture(args.output, args.device_type, include_guest=args.include_guest)
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Campus capture failed: {error}\n")
    print(f"Exported {len(SAMPLE_SCREENS) + (len(SCREENS) if args.include_guest else 0)} SwiftUI captures to {args.output}")
