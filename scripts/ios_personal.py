"""Build or inspect the unsigned UniPO iPhone Debug input for local personal signing.

This command has no Apple login, device, provisioning, signing or distribution step.
Only a scratch XcodeGen project's iPhoneOS Debug settings are changed.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile
from xml.parsers.expat import ExpatError

if __package__:
    from . import verify_ios_product as product
else:
    import verify_ios_product as product

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = "com.unipo.campus.dev5"
LABEL = "UniPO 体验"
APP = "Payload/UniPO.app/"
LOCAL_URL = "https://campus.unipo.invalid/api/v1"
PERSONAL_BUILD = "50004"
MAX_BYTES = 320 * 1024 * 1024


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def check_macho(data):
    """arm64 simulators and iPhones use the same CPU. Check the linker platform too."""
    require(len(data) >= 32, "Missing Mach-O header")
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", data)
    require((magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2), "Expected an arm64 executable")
    end = 32 + size
    require(end <= len(data) and 0 < count <= size // 8, "Invalid load command table")
    pos, platforms = 32, []
    for _ in range(count):
        require(pos + 8 <= end, "Truncated load command")
        command, length = struct.unpack_from("<II", data, pos)
        require(length >= 8 and length % 8 == 0 and pos + length <= end, "Invalid load command")
        if command == 0x32:  # LC_BUILD_VERSION
            require(length >= 24, "Invalid build version command")
            platforms.append(struct.unpack_from("<I", data, pos + 8)[0])
        pos += length
    require(pos == end and platforms == [2], "Expected a single physical iOS platform")


def check_member(info):
    name = info.filename
    path = PurePosixPath(name)
    mode = info.external_attr >> 16
    require(name == info.orig_filename and name.startswith(APP) and name == str(path)
            and not any(c in name for c in ("\\", ":", "\x00")) and ".." not in path.parts
            and not info.is_dir() and stat.S_IFMT(mode) in (0, stat.S_IFREG)
            and not info.flag_bits & 1 and info.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED),
            "Unexpected IPA entry or link")
    relative = name[len(APP):].casefold()
    require(not relative.endswith((".appex", ".mobileprovision", ".provisionprofile", ".p12", ".p8", ".pem",
                                    ".entitlements", ".cer", ".key", ".swift", ".dylib", ".xctest"))
            and all(p not in {"_codesignature", "plugins", "sc_info", "frameworks", "watch"}
                    and not p.endswith((".app", ".appex", ".framework", ".xctest")) for p in relative.split("/")),
            "Unexpected signing material, nested code or test bundle")
    if relative == "unipo":
        require(mode & stat.S_IXUSR, "App binary is not executable")


def verify_ipa(ipa: Path, project: Path) -> dict:
    declared, version, build = product._declaration(project, "UniPO")
    require(declared == "com.unipo.app" and int(PERSONAL_BUILD) > int(build), "Unexpected main target")
    build = PERSONAL_BUILD
    require(not ipa.is_symlink() and ipa.is_file() and 0 < ipa.stat().st_size <= MAX_BYTES,
            "Expected an unsigned iPhone archive")
    with ipa.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
        stream.seek(0)
        try:
            with zipfile.ZipFile(stream) as archive, tempfile.TemporaryDirectory() as tmp:
                members = archive.infolist()
                require(1 <= len(members) <= 5000 and sum(i.file_size for i in members) <= MAX_BYTES,
                        "Unexpected size or member count")
                seen = set()
                for item in members:
                    check_member(item)
                    key = item.filename.casefold()
                    require(key not in seen, "Duplicate IPA member")
                    seen.add(key)
                require(archive.testzip() is None, "Damaged IPA")
                info = plistlib.loads(archive.read(APP + "Info.plist"))
                expected = {"CFBundleIdentifier": BUNDLE, "CFBundleName": "UniPO", "CFBundleShortVersionString": version,
                            "CFBundleVersion": build, "CFBundlePackageType": "APPL", "CFBundleExecutable": "UniPO",
                            "CFBundleDisplayName": LABEL, "CFBundleSupportedPlatforms": ["iPhoneOS"],
                            "DTPlatformName": "iphoneos", "UIDeviceFamily": [1], "MinimumOSVersion": "17.0",
                            "API_BASE_URL": LOCAL_URL, "UNIPO_PERSONAL_CAMPUS": True}
                require(isinstance(info, dict), "Invalid Info.plist")
                product.check_navigation_design(info)
                for key, value in expected.items():
                    require(info.get(key) == value and type(info.get(key)) is type(value), f"Unexpected device setting {key}")
                require("CFBundleURLTypes" not in info and "UNIPO_PASSWORD_LOGIN" not in info,
                        "Unexpected link handler or password login setting")
                sdk = info.get("DTSDKName")
                require(isinstance(sdk, str) and re.fullmatch(r"iphoneos[0-9]+(?:\.[0-9]+)*", sdk),
                        "Missing iPhoneOS SDK version")
                check_macho(archive.read(APP + "UniPO"))
                require(archive.getinfo(APP + "Assets.car").file_size, "Missing compiled assets")
                scenes = scene_files(project)
                supplied = {name for name in archive.namelist() if name.startswith(APP + "TrialScenes/") and not name.endswith("/")}
                require(supplied == {APP + "TrialScenes/" + item.name for item in scenes}, "Incomplete campus imagery")
                for scene in scenes:
                    require(archive.read(APP + "TrialScenes/" + scene.name) == scene.read_bytes(), "Changed campus imagery")
                (Path(tmp) / "PrivacyInfo.xcprivacy").write_bytes(archive.read(APP + "PrivacyInfo.xcprivacy"))
                product._privacy(Path(tmp))
                for filename in product.RESOURCES:
                    original = product._file(project / "UniPO/Resources", filename).read_bytes()
                    require(archive.read(APP + filename) == original, "Changed study resources")
        except (KeyError, zipfile.BadZipFile, plistlib.InvalidFileException, ExpatError, EOFError,
                OverflowError, struct.error) as exc:
            raise ValueError("Malformed or incomplete IPA") from exc
    return {"bundleId": BUNDLE, "version": version, "build": build, "platform": "iphoneos",
            "architecture": "arm64", "sdk": sdk, "minimumOS": "17.0", "apiBaseURL": LOCAL_URL,
            "defaultMode": "local-campus", "sceneCount":len(scenes),
            "configuration": "Debug", "displayName": LABEL, "sha256": digest, "signedForDevice": False}


def scene_files(project):
    folder = project / "PersonalCampus/TrialScenes"
    require(folder.is_dir() and not folder.is_symlink(), "Missing TrialScenes")
    images = sorted(folder.iterdir())
    expected = set("""
        basket bike blackcat book books bowl0 bowl11 bowl12 bowl14 bowl17 bowl2 bowl8 calico camera
        camera2 camera4 campus cat city coding coffee courtyard dog eastcourt eventgallery eventresume
        flower food food2 forest gold grey guitar keyboard kitten lake lakewalk laptop library
        nightstall note ocean orange paint phones phones2 pink quietfloor rain shoe sleepy sunset uni
        pfp1 pfp2 pfp3 pfp5 pfp6 pfp7 pfp8 pfp9 pfp10 pfp11 pfp12 pfp13 pfp14 pfp15 pfp16 pfp17 pfp18
        """.split())
    require({item.stem for item in images} == expected and len(images) == len(expected),
            "Incorrect catalogue of bundled scenes")
    for item in images:
        require(not item.is_symlink() and item.is_file() and re.fullmatch(r"[a-z0-9]+\.webp", item.name)
                and 0 < item.stat().st_size < 2 * 1024 * 1024 and item.read_bytes()[8:12] == b"WEBP",
                "Unexpected trial scene")
    return images


def personal_sources(project, scratch):
    """Build only from local modules. Keep all synthetic routes outside the shipping Swift packages."""
    folder = project / "PersonalCampus"
    for name in ("UniPOCore", "UniPOUI", "UniPOFeatures"):
        pkg = scratch / "Packages" / name
        manifest = pkg / "Package.swift"
        code = manifest.read_text(encoding="utf-8")
        anchor = {"UniPOCore": '.target(name: "UniPOCore"',
                  "UniPOUI": '.target(name: "UniPOUI", dependencies: [.product(name: "UniPOCore", package: "UniPOCore")]',
                  "UniPOFeatures": '.product(name: "UniPOUI", package: "UniPOUI")\n            ]'}[name]
        require(code.count(anchor) == 1, "Unrecognized Swift package configuration")
        flags = ', swiftSettings: [.define("UNIPO_PERSONAL", .when(configuration: .debug))]'
        manifest.write_text(code.replace(anchor, anchor + flags), encoding="utf-8")
        if name != "UniPOUI":
            source = folder / name.removeprefix("UniPO")
            for item in source.glob("Trial*.swift"):
                dest = pkg / "Sources" / name / item.name
                require(not item.is_symlink() and not dest.exists(), "Unexpected source collision")
                dest.write_text("#if DEBUG && UNIPO_PERSONAL\n" + item.read_text(encoding="utf-8")
                                + "\n#endif\n", encoding="utf-8")
    tests = scratch / "Packages/UniPOCore/Tests/UniPOCoreTests"
    tests.mkdir(parents=True, exist_ok=True)
    for item in (folder / "Tests").glob("Trial*Tests.swift"):
        shutil.copyfile(item, tests / item.name)
    require((tests / "TrialCampusTests.swift").is_file(), "Missing preview tests")
    shutil.copyfile(folder / "UITests/TrialJourneyTests.swift", scratch / "UniPOUITests/TrialJourneyTests.swift")
    art = scratch / "TrialScenes"
    art.mkdir()
    for scene in scene_files(project):
        shutil.copyfile(scene, art / scene.name)


def stage(project, scratch):
    """Leave the real project, simulator keychain signing and Release checks unchanged."""
    source = (project / "project.yml").read_text(encoding="utf-8-sig")
    marker = "        Debug:\n          INFOPLIST_FILE: DebugInfo.plist\n"
    require(source.count(marker) == 1, "Unexpected Debug configuration")
    start, tail = source.split(marker)
    debug, finish = tail.split("    dependencies:\n", 1)
    require("UNIPO_API_BASE_URL: " + product.LOOPBACK in debug and
            "UniPO/UniPO.personal.entitlements" in debug and
            product._plist(project / "UniPO", "UniPO.personal.entitlements") == {},
            "Expected isolated Debug settings and empty personal capabilities")
    for key, value in (("CODE_SIGNING_ALLOWED", "NO"), ("DEVELOPMENT_TEAM", '""'),
                       ("PRODUCT_BUNDLE_IDENTIFIER", BUNDLE)):
        field = f'          "{key}[sdk=iphoneos*]": '
        debug, hits = re.subn("^" + re.escape(field) + ".*$", field + value, debug, flags=re.MULTILINE)
        require(hits == 1, "Unexpected device setting " + key)
    debug += '          "ENABLE_DEBUG_DYLIB[sdk=iphoneos*]": NO\n'
    debug = debug.replace(product.LOOPBACK, LOCAL_URL)
    debug += f'          CURRENT_PROJECT_VERSION: "{PERSONAL_BUILD}"\n'
    debug += '          SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) DEBUG UNIPO_PERSONAL"\n'
    resource = "      - path: UniPO/Resources/PrivacyInfo.xcprivacy"
    require(start.count(resource) == 1, "Unexpected host resource configuration")
    start = start.replace(resource, "      - path: TrialScenes\n        type: folder\n        buildPhase: resources\n" + resource)
    target = "  UniPOUITests:\n"
    require(finish.count(target) == 1, "Expected one UI test target")
    before_ui, ui = finish.split(target)
    ui = ui.replace("UniPOUITests/GuestNavigationTests.swift", "UniPOUITests/TrialJourneyTests.swift")
    ui = ui.replace("TEST_TARGET_NAME: UniPOGuestHost", "TEST_TARGET_NAME: UniPO")
    ui = ui.replace("- target: UniPOGuestHost", "- target: UniPO")
    ui = ui.replace("        UniPOGuestHost: [test]\n", "").replace("        UniPOTests: [test]\n", "")
    ui = ui.replace("        - UniPOTests\n", "")
    require("TEST_TARGET_NAME: UniPO\n" in ui and "UniPOGuestHost" not in ui, "Unexpected UI test host")
    finish = before_ui + target + ui
    scratch.mkdir()
    for name in ("Packages", "UniPO", "UniPOTests", "UniPOUITests"):
        shutil.copytree(project / name, scratch / name,
                        ignore=shutil.ignore_patterns(".build", ".swiftpm", ".git", "xcuserdata", ".DS_Store", "Tests"))
    personal_sources(project, scratch)
    (scratch / "project.yml").write_text(start + marker + debug + "    dependencies:\n" + finish, encoding="utf-8")
    plist = product._plist(project, "DebugInfo.plist")
    product.check_navigation_design(plist)
    plist.pop("CFBundleURLTypes", None)  # No competition with a regular install for unipo:// links.
    plist["CFBundleDisplayName"] = LABEL
    plist["UNIPO_PERSONAL_CAMPUS"] = True
    (scratch / "DebugInfo.plist").write_bytes(plistlib.dumps(plist))
    scripts = scratch.parent / "scripts"
    scripts.mkdir()
    shutil.copyfile(ROOT / "scripts/release-preflight.py", scripts / "release-preflight.py")


def build_ipa(output: Path, project: Path):
    require(sys.platform == "darwin", "Build on macOS using Xcode, or inspect an existing IPA on Windows")
    require(output.suffix == ".ipa" and not output.exists() and not output.is_symlink(), "Use a new .ipa file")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="unipo-personal-", dir=output.parent) as temp:
        path = Path(temp).resolve()
        scratch, derived = path / "ios", path / "build"
        stage(project, scratch)
        subprocess.run(["xcodegen", "generate"], cwd=scratch, check=True)
        subprocess.run(["xcodebuild", "-quiet", "-project", "UniPO.xcodeproj", "-scheme", "UniPO",
                        "-configuration", "Debug", "-sdk", "iphoneos", "-destination", "generic/platform=iOS",
                        "-disableAutomaticPackageResolution", "-skipPackageUpdates",
                        "-derivedDataPath", str(derived), "build"], cwd=scratch, check=True)
        app = derived / "Build/Products/Debug-iphoneos/UniPO.app"
        require(app.is_dir() and not app.is_symlink(), "Missing iPhoneOS product")
        staged = path / "unsigned.ipa"
        with zipfile.ZipFile(staged, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as archive:
            for item in sorted(app.rglob("*")):
                require(not item.is_symlink(), "Symlink in iPhoneOS product")
                if item.is_file():
                    archive.write(item, APP + item.relative_to(app).as_posix())
        receipt = verify_ipa(staged, project)
        with staged.open("rb") as source, output.open("xb") as dest:
            shutil.copyfileobj(source, dest)
    return receipt


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["build", "verify"])
    parser.add_argument("ipa", type=Path)
    args = parser.parse_args()
    try:
        command = build_ipa if args.action == "build" else verify_ipa
        print(json.dumps(command(args.ipa, ROOT / "ios"), sort_keys=True, ensure_ascii=False))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Personal iPhone build check failed. {error}\n")
