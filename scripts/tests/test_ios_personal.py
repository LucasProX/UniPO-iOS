"""Offline checks for an unsigned device IPA. No Xcode, accounts, devices or credentials."""
import hashlib
import json
from pathlib import Path
import plistlib
import stat
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

SCRIPTS = Path(__file__).resolve().parents[1]
IOS = SCRIPTS.parent / "ios"
RESOURCES = IOS / "UniPO/Resources"
sys.path.insert(0, str(SCRIPTS))
from ios_personal import verify_ipa, PERSONAL_BUILD, LOCAL_URL, scene_files, stage  # noqa: E402
from verify_ios_product import LOOPBACK, RESOURCES as GUIDES, _declaration  # noqa: E402


APP = "Payload/UniPO.app/"
BUNDLE = "com.unipo.campus.dev5"
EXECUTABLE = stat.S_IFREG | 0o755
FILE = stat.S_IFREG | 0o644


def device_binary(*, cpu=0x0100000C, kind=2, platform=2, command_size=24, commands=1):
    """Minimal little-endian Mach-O 64 with LC_BUILD_VERSION for iOS 17, SDK 26.5."""
    version = struct.pack("<6I", 0x32, command_size, platform, 17 << 16, (26 << 16) | (5 << 8), 0)
    header = struct.pack("<8I", 0xFEEDFACF, cpu, 0, kind, commands, len(version), 0x00200084, 0)
    return header + version


class PersonalIPATests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.ipa = self.root / "UniPO-Unsigned.ipa"
        _, self.version, self.build = _declaration(IOS, "UniPO")
        self.build = PERSONAL_BUILD
        self.info = {
            "CFBundleDisplayName": "UniPO 体验", "CFBundleName": "UniPO", "CFBundleExecutable": "UniPO",
            "CFBundleIdentifier": BUNDLE, "CFBundleShortVersionString": self.version,
            "CFBundleVersion": self.build, "CFBundlePackageType": "APPL", "MinimumOSVersion": "17.0",
            "API_BASE_URL": LOCAL_URL, "UNIPO_PERSONAL_CAMPUS": True, "UIDeviceFamily": [1], "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "DTPlatformName": "iphoneos", "DTSDKName": "iphoneos26.5",
        }
        self.files = {
            "Info.plist": plistlib.dumps(self.info, fmt=plistlib.FMT_BINARY),
            "UniPO": device_binary(), "Assets.car": b"synthetic asset catalog",
            "PrivacyInfo.xcprivacy": (RESOURCES / "PrivacyInfo.xcprivacy").read_bytes(),
            **{"TrialScenes/" + item.name: item.read_bytes() for item in scene_files(IOS)},
            **{name: (RESOURCES / name).read_bytes() for name in GUIDES},
        }

    def write_ipa(self, *, modes=None, extra=()):
        def write(path, data, mode):
            item = zipfile.ZipInfo(path)
            # ZipInfo's constructor normalizes backslashes on Windows. Keep the
            # malicious raw path in both ZIP records for the cross-platform test.
            item.filename = path
            item.create_system = 3
            item.external_attr = mode << 16
            bundle.writestr(item, data, compress_type=zipfile.ZIP_DEFLATED)

        with zipfile.ZipFile(self.ipa, "w") as bundle:
            for name, data in self.files.items():
                default = EXECUTABLE if name == "UniPO" else FILE
                write(APP + name, data, (modes or {}).get(name, default))
            with warnings.catch_warnings():
                warnings.filterwarnings("ignore", message="Duplicate name:", category=UserWarning)
                for path, data in extra:
                    write(path, data, FILE)

    def reject(self, **options):
        self.write_ipa(**options)
        with self.assertRaises(ValueError):
            verify_ipa(self.ipa, IOS)

    def reject_info(self, changes):
        for key, value in changes:
            changed = plistlib.dumps(dict(self.info, **{key: value}), fmt=plistlib.FMT_BINARY)
            with self.subTest(field=key, value=value), patch.dict(self.files, {"Info.plist": changed}):
                self.reject()

    def test_device_receipt_matches_archive_and_main_project(self):
        self.write_ipa()
        raw = self.ipa.read_bytes()
        result = json.loads(json.dumps(verify_ipa(self.ipa, IOS)))
        self.assertEqual(result["bundleId"], BUNDLE)
        self.assertEqual(result["platform"], "iphoneos")
        self.assertEqual(result["version"], self.version)
        self.assertEqual(result["build"], self.build)
        self.assertEqual(result["sha256"], hashlib.sha256(raw).hexdigest())
        self.assertEqual(self.ipa.read_bytes(), raw)

    def test_identity_and_release_version_cannot_drift(self):
        self.reject_info([
            ("CFBundleDisplayName", "UniPO"), ("CFBundleIdentifier", "com.unipo.app"),
            ("CFBundleIdentifier", "com.unipo.uitests.guest"), ("CFBundleName", "UniPOGuestHost"),
            ("CFBundleExecutable", "UniPOGuestHost"), ("CFBundlePackageType", "FMWK"),
            ("CFBundleShortVersionString", "0.0.1"), ("CFBundleVersion", "1"),
        ])

    def test_simulator_platform_and_wrong_device_metadata(self):
        self.reject_info([
            ("DTPlatformName", "iphonesimulator"), ("DTSDKName", "iphonesimulator26.5"),
            ("CFBundleSupportedPlatforms", ["iPhoneSimulator"]),
            ("CFBundleSupportedPlatforms", ["iPhoneOS", "iPhoneSimulator"]),
            ("MinimumOSVersion", "16.0"), ("UIDeviceFamily", [1, 2]),
            ("UIDesignRequiresCompatibility", True), ("UIDesignRequiresCompatibility", "YES"),
        ])

    def test_local_campus_is_exact_and_no_production_deep_link_is_registered(self):
        self.reject_info([
            ("API_BASE_URL", "https://campus.example.org/api/v1"),
            ("API_BASE_URL", "http://127.0.0.1:8080/api/v1"),
            ("API_BASE_URL", LOOPBACK), ("UNIPO_PERSONAL_CAMPUS", False),
            ("API_BASE_URL", LOOPBACK + "?extra=1"),
            ("CFBundleURLTypes", [{"CFBundleURLSchemes": ["unipo"]}]),
        ])

    def test_binary_must_be_a_device_arm64_executable_independent_of_plist(self):
        for label, data in (
            ("non-Mach-O", b"this is not a binary"), ("truncated header", device_binary()[:12]),
            ("x86_64", device_binary(cpu=0x01000007)), ("library", device_binary(kind=6)),
            ("arm64 simulator", device_binary(platform=7)), ("macOS", device_binary(platform=1)),
            ("missing build command", device_binary(commands=0)),
            ("truncated command", device_binary()[:-1]), ("zero command size", device_binary(command_size=0)),
            ("oversized command", device_binary(command_size=64)),
        ):
            with self.subTest(case=label), patch.dict(self.files, {"UniPO": data}):
                self.reject()

    def test_missing_required_member_or_invalid_plist(self):
        for name in list(self.files):
            with self.subTest(missing=name), patch.dict(self.files):
                del self.files[name]
                self.reject()
        for name, data in (("Info.plist", b"bad plist"), ("Info.plist", plistlib.dumps([])),
                           ("PrivacyInfo.xcprivacy", plistlib.dumps({"NSPrivacyAccessedAPITypes": []})),
                           ("Assets.car", b"")):
            with self.subTest(invalid=name), patch.dict(self.files, {name: data}):
                self.reject()

    def test_every_offline_guide_must_match_source_bytes(self):
        self.assertEqual(set(GUIDES), {"GuideChecks.json", "StudyGuides.json", "StudyTracks.json"})
        for name in GUIDES:
            # Whitespace preserves a valid JSON payload while changing its provenance.
            changed = self.files[name] + b"\n "
            self.assertEqual(json.loads(changed), json.loads(self.files[name]))
            with self.subTest(name=name), patch.dict(self.files, {name: changed}):
                self.reject()

    def test_unsigned_product_cannot_contain_a_profile_or_signature(self):
        for name in ("embedded.mobileprovision", "_CodeSignature/CodeResources"):
            with self.subTest(name=name):
                self.reject(extra=[(APP + name, b"synthetic marker")])

    def test_duplicate_outside_and_unsafe_paths(self):
        for name in (APP + "Info.plist", "README.txt", "Payload/Other.app/Info.plist",
                     APP + "../Other.app/Info.plist", APP + "sub/../../escape", APP + "sub\\thing",
                     "/Payload/UniPO.app/other", APP + "./Assets.car"):
            with self.subTest(name=name):
                self.reject(extra=[(name, self.files["Info.plist"])])

    def test_permissions_and_symlinks(self):
        self.reject(modes={"UniPO": FILE})
        for name in ("UniPO", "Info.plist", "StudyGuides.json"):
            with self.subTest(link=name):
                self.reject(modes={name: stat.S_IFLNK | 0o777})

    def test_incomplete_campus_cannot_ship(self):
        self.files.pop("TrialScenes/orange.webp")
        self.reject()

    def test_staging_uses_real_app_and_does_not_change_main_project(self):
        dest = self.root / "ios"
        original = (IOS / "project.yml").read_bytes()
        stage(IOS, dest)
        self.assertEqual((IOS / "project.yml").read_bytes(), original)
        spec = (dest / "project.yml").read_text(encoding="utf-8")
        self.assertIn("TEST_TARGET_NAME: UniPO\n", spec)
        self.assertIn(LOCAL_URL, spec)
        self.assertIn("TrialJourneyTests.swift", spec)
        self.assertIn('CURRENT_PROJECT_VERSION: "' + PERSONAL_BUILD + '"', spec)
        self.assertNotIn("CFBundleURLTypes", plistlib.loads((dest / "DebugInfo.plist").read_bytes()))
        self.assertEqual(len(list((dest / "TrialScenes").glob("*.webp"))), 70)
        for name in ("UniPOCore", "UniPOUI", "UniPOFeatures"):
            self.assertIn('define("UNIPO_PERSONAL", .when(configuration: .debug))',
                          (dest / "Packages" / name / "Package.swift").read_text(encoding="utf-8"))

    def test_not_an_archive(self):
        self.ipa.write_bytes(b"synthetic incomplete IPA")
        with self.assertRaises(ValueError):
            verify_ipa(self.ipa, IOS)


if __name__ == "__main__":
    unittest.main()
