"""Контрольные данные в памяти. Apple SDK, учётная запись и подпись не нужны."""
import contextlib
import hashlib
import io
import plistlib
from pathlib import Path
import struct
import unittest
from unittest.mock import patch
import warnings
import zipfile

from Scripts import verify_ipa as check

ROOT = Path(__file__).resolve().parents[2]
APP = "Payload/Jarvis3.app/"
EXE = APP + "Jarvis3"
IDENTIFIER = "app.personal.jarvis3.voice"


def built_info():
    info = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
    info.update(CFBundleName="Jarvis3", CFBundleIdentifier=IDENTIFIER,
                CFBundleExecutable="Jarvis3", DTPlatformName="iphoneos",
                CFBundleSupportedPlatforms=["iPhoneOS"], UIDeviceFamily=[1],
                MinimumOSVersion="26.0")
    return info


def headers(platform=2, minimum=26, cpu=0x0100000C, kind=2):
    # Упрощённые заголовки с одной секцией. Исполняемого кода нет.
    start = 32 + 32 + 24 + 152
    header = struct.pack("<8I", 0xFEEDFACF, cpu, 0, kind, 3, start - 32, 0, 0)
    build = struct.pack("<8I", 0x32, 32, platform, minimum << 16, 26 << 16, 1, 3, 0)
    main = struct.pack("<IIQQ", 0x80000028, 24, start, 0)
    text = struct.pack("<II16s4Q4I", 0x19, 152, b"__TEXT", 0, 4096,
                       0, start + 4, 5, 5, 1, 0)
    section = struct.pack("<16s16sQQ8I", b"__text", b"__TEXT", start, 4,
                          start, 2, 0, 0, 0x80000400, 0, 0, 0)
    return header + build + main + text + section + bytes(4)


def archive(info=None, image=None, mode=0o100755, extras=(), fmt=plistlib.FMT_BINARY):
    source = io.BytesIO()
    with zipfile.ZipFile(source, "w") as z:
        z.writestr("Payload/", b"")
        z.writestr(APP, b"")
        z.writestr(APP + "Info.plist",
                   plistlib.dumps(built_info() if info is None else info, fmt=fmt))
        for path, data, perms in [(EXE, headers() if image is None else image, mode), *extras]:
            entry = zipfile.ZipInfo(path)
            entry.create_system = 3
            entry.external_attr = perms << 16
            with warnings.catch_warnings():
                warnings.filterwarnings("ignore", "Duplicate name")
                z.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)
    source.seek(0)
    return source


class PackagingCLI(unittest.TestCase):
    def test_lipo_architecture_arguments_are_last(self):
        import shlex
        lines = (ROOT / "Scripts/package-ipa.sh").read_text().splitlines()
        commands = [shlex.split(line) for line in lines if line.strip().startswith("xcrun lipo ")]
        self.assertEqual(commands, [["xcrun", "lipo", "$app/Jarvis3", "-verify_arch", "arm64"]])


class PackageValidation(unittest.TestCase):
    def test_command_line_without_writing_any_packages(self):
        source = archive()
        digest = hashlib.sha256(source.getvalue()).hexdigest()
        output = io.StringIO()
        with patch.object(Path, "open", return_value=source), contextlib.redirect_stdout(output):
            self.assertEqual(check.main(["sample.ipa", "--bundle-id", IDENTIFIER]), 0)
        self.assertIn(digest, output.getvalue())
        error = io.StringIO()
        with patch.object(Path, "open", return_value=io.BytesIO(b"bad")), contextlib.redirect_stderr(error):
            self.assertNotEqual(check.main(["sample.ipa"]), 0)
        self.assertIn("не пройдена", error.getvalue())

    def test_digest_and_bundle_id(self):
        source = archive(extras=[(APP + "Metadata.appintents/extract.actionsdata",
                                  b"metadata", 0o100644)])
        self.assertEqual(check.verify(source), hashlib.sha256(source.getvalue()).hexdigest())
        info = dict(built_info(), CFBundleIdentifier="test.private.jarvis")
        custom = archive(info=info, fmt=plistlib.FMT_XML)
        with self.assertRaises(ValueError):
            check.verify(custom)
        self.assertEqual(check.verify(custom, "test.private.jarvis"),
                         hashlib.sha256(custom.getvalue()).hexdigest())

    def test_platform_data(self):
        for field, value in {
            "CFBundleExecutable": "Other", "CFBundlePackageType": "BNDL",
            "DTPlatformName": "iphonesimulator", "MinimumOSVersion": "27.0",
            "CFBundleSupportedPlatforms": ["iPhoneSimulator"], "UIDeviceFamily": [2],
            "UIBackgroundModes": ["audio"], "CFBundleURLTypes": [],
            "CFBundleVersion": "$(PRODUCT_NAME)",
        }.items():
            with self.subTest(field=field), self.assertRaises(ValueError):
                check.verify(archive(info={**built_info(), field: value}))

    def test_no_missing_or_blank_permission(self):
        for field in [key for key in built_info() if key.endswith("UsageDescription")]:
            info = built_info()
            info[field] = "   "
            with self.subTest(field=field), self.assertRaises(ValueError):
                check.verify(archive(info=info))

    def test_reject_simulator_object_file_old_platform_x86_and_data(self):
        with self.assertRaisesRegex(ValueError, "симулятор"):
            check.verify(archive(image=headers(platform=7)))
        for data in [headers(kind=1), headers(cpu=0x01000007), headers(minimum=25),
                     headers(platform=1), b"empty", headers()[:-1]]:
            with self.subTest(size=len(data)), self.assertRaises(ValueError):
                check.verify(archive(image=data))
        with self.assertRaises(ValueError):
            check.verify(archive(mode=0o100644))

    def test_malformed_commands_and_entry_point(self):
        for offset, value in [
            (16, 0xFFFFFFFF), (20, 0), (32, 0), (32, 0x25), (36, 0), (36, 33),
            (48, 0), (52, 200), (64, 0), (72, 0), (72, 0xFFFF),
            (136, 0xFFFFFF), (148, 1), (152, 0), (208, 0),
        ]:
            data = bytearray(headers())
            struct.pack_into("<I", data, offset, value)
            with self.subTest(offset=offset, value=value), self.assertRaises(ValueError):
                check.verify(archive(image=bytes(data)))

    def test_reject_duplicate_paths_and_foreign_payloads(self):
        for path in [
            EXE, APP + "jarvis3", EXE + "/file", APP + "dir/../x", APP + "dir\\x",
            APP + "X:stream", APP + "embedded.mobileprovision", APP + ".env.local",
            APP + "hidden.p12", APP + "PlugIns/Other.appex/Info.plist",
            "Payload/Other.app/binary", "/absolute", "other",
        ]:
            with self.subTest(path=path), self.assertRaises(ValueError):
                check.verify(archive(extras=[(path, b"data", 0o100644)]))
        with self.assertRaises(ValueError):
            check.verify(archive(extras=[(APP + "symlink", b"data", 0o120777)]))
        with self.assertRaises(ValueError):
            check.verify(archive(extras=[(APP + "other", headers(), 0o100755)]))

    def test_detect_key_patterns_without_printing_value(self):
        synthetic = b"gsk_" + b"x" * 25
        for data in [synthetic, b"a" * (1024 * 1024 - 10) + synthetic,
                     synthetic.decode().encode("utf-16le"), synthetic.decode().encode("utf-16be")]:
            with self.assertRaises(ValueError) as error:
                check.verify(archive(extras=[(APP + "data", data, 0o100644)]))
            self.assertNotIn(synthetic.decode(), str(error.exception))

    def test_damaged_resource_crc(self):
        stream = archive(extras=[(APP + "resource", b"text", 0o100644)])
        with zipfile.ZipFile(stream) as z:
            entry = z.getinfo(APP + "resource")
        data = bytearray(stream.getvalue())
        data[entry.header_offset + 30 + len(entry.filename)] ^= 4
        with self.assertRaises(ValueError):
            check.verify(io.BytesIO(data))


if __name__ == "__main__":
    unittest.main()
