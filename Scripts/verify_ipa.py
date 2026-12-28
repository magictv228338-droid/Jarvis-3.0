#!/usr/bin/env python3
"""Структура Release для iPhone до переподписи. Не запускает код и не извлекает файлы."""
import argparse
import hashlib
import plistlib
from pathlib import Path
import re
import stat
import struct
import sys
import unicodedata
import zipfile
import zlib

APP = "Payload/Jarvis3.app/"
EXECUTABLE = APP + "Jarvis3"
PLIST = APP + "Info.plist"
BUNDLE_ID = "app.personal.jarvis3.voice"
MIB = 1024 * 1024
SECRET = re.compile(rb"gsk_[A-Za-z0-9_-]{18,}|-----BEGIN [A-Z ]{0,32}PRIVATE[ ]KEY-----")
UTF16_KEY = re.compile(rb"g\0s\0k\0_\0(?:[A-Za-z0-9_-]\0){17}[A-Za-z0-9_-]")
MACH_MAGICS = (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe",
               b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf")
PERMISSIONS = ("Microphone", "SpeechRecognition", "CalendarsFullAccess",
               "CalendarsWriteOnlyAccess", "RemindersFullAccess", "AlarmKit")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def verify_info(data, bundle_id):
    try:
        info = plistlib.loads(data)
    except Exception as exc:
        raise ValueError("Повреждён Info.plist.") from exc
    require(isinstance(info, dict), "В Info.plist ожидался словарь.")
    require(re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+", bundle_id),
            "Недопустимый ожидаемый Bundle ID.")
    for key, value in {
        "CFBundlePackageType": "APPL", "CFBundleExecutable": "Jarvis3",
        "CFBundleName": "Jarvis3", "CFBundleIdentifier": bundle_id,
        "DTPlatformName": "iphoneos", "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "UIDeviceFamily": [1],
    }.items():
        require(info.get(key) == value, f"Неверное поле {key} в Info.plist.")
    require(info.get("MinimumOSVersion") in ("26", "26.0", "26.0.0"), "Ожидается iOS 26.0.")
    require("UIBackgroundModes" not in info, "Обнаружены неожиданные фоновые режимы.")
    urls = info.get("CFBundleURLTypes")
    require(isinstance(urls, list) and len(urls) == 1 and isinstance(urls[0], dict)
            and urls[0].get("CFBundleURLSchemes") == ["jarvis3"], "Проверьте схему jarvis3.")
    for key in ["CFBundleVersion", "CFBundleShortVersionString",
                *("NS" + name + "UsageDescription" for name in PERMISSIONS)]:
        value = info.get(key)
        require(isinstance(value, str) and value.strip() and "$(" not in value,
                f"Не задано поле {key} в Info.plist.")


def verify_macho(image):
    """Один arm64 MH_EXECUTE, как в Release-iphoneos единственного target приложения."""
    require(len(image) >= 32, "Обрезан заголовок Mach-O.")
    magic, cpu, subtype, kind, count, size = struct.unpack_from("<6I", image)
    require(magic == 0xFEEDFACF and cpu == 0x0100000C and (subtype & 0xFFFFFF) in (0, 1),
            "Нужен один 64-битный Mach-O arm64 для iPhone.")
    require(kind == 2, "Mach-O не является исполняемым файлом MH_EXECUTE.")
    pos, end = 32, 32 + size
    require(0 < count <= min(size // 8, 4096) and end <= len(image),
            "Повреждена таблица команд Mach-O.")
    has_build = False
    entry = code = None
    for _ in range(count):
        require(pos + 8 <= end, "Обрезан заголовок команды Mach-O.")
        command, length = struct.unpack_from("<2I", image, pos)
        require(length >= 8 and length % 8 == 0 and pos + length <= end,
                "Неверная длина команды Mach-O.")
        if command == 0x32:  # LC_BUILD_VERSION
            require(not has_build and length >= 24, "Неверная LC_BUILD_VERSION.")
            platform, minimum, sdk, tools = struct.unpack_from("<4I", image, pos + 8)
            require(length == 24 + 8 * tools, "Повреждена LC_BUILD_VERSION.")
            require(platform == 2, "Нужна платформа iOS для устройства. Исключите симулятор.")
            require(minimum == 26 << 16 and sdk >= minimum, "Проверьте версию iOS и SDK в Mach-O.")
            has_build = True
        elif command == 0x80000028:  # LC_MAIN
            require(length == 24 and entry is None, "Неверная LC_MAIN.")
            entry, = struct.unpack_from("<Q", image, pos + 8)
        elif command == 0x19:  # LC_SEGMENT_64
            require(length >= 72, "Обрезан сегмент Mach-O.")
            offset, span, _, prot, nsects = struct.unpack_from("<QQIII", image, pos + 40)
            require(offset + span <= len(image) and length == 72 + 80 * nsects,
                    "Повреждены сегменты Mach-O.")
            if image[pos + 8:pos + 24].rstrip(b"\0") == b"__TEXT":
                require(offset == 0 and prot & 4, "Сегмент __TEXT не исполняемый.")
                for section in range(pos + 72, pos + length, 80):
                    if image[section:section + 16].rstrip(b"\0") == b"__text":
                        section_size, start = struct.unpack_from("<QI", image, section + 40)
                        require(code is None and end <= start and start + section_size <= span,
                                "Повреждена секция __text.")
                        code = range(start, start + section_size)
        elif command in (0x24, 0x25, 0x2F, 0x30):
            raise ValueError("Устаревшая или противоречивая платформа в Mach-O.")
        pos += length
    require(pos == end and has_build, "Нет корректной LC_BUILD_VERSION для iOS.")
    require(code is not None and entry is not None and entry % 4 == 0 and entry in code,
            "Нет точки входа в секции кода Mach-O.")


def check_entries(archive):
    entries = archive.infolist()
    require(len(entries) <= 4096 and sum(e.file_size for e in entries) <= 512 * MIB,
            "IPA превышает ожидаемый размер проекта.")
    seen, files, directories = set(), set(), set()
    for item in entries:
        path = item.filename
        parts = path.removesuffix("/").split("/")
        require(item.orig_filename == path and len(path) <= 1024 and "\\" not in path
                and ":" not in path and all(c.isprintable() for c in path)
                and all(part and not part.endswith((".", " ")) for part in parts),
                "Недопустимый путь в ZIP.")
        require(path == "Payload/" or path.startswith(APP), "Обнаружен лишний объект в IPA.")
        key = unicodedata.normalize("NFC", "/".join(parts)).casefold()
        parents = {key[:i] for i, char in enumerate(key) if char == "/"}
        require(key not in seen and not files.intersection(parents)
                and (item.is_dir() or key not in directories), "Дублирование или конфликт путей.")
        seen.add(key)
        directories.update(parents)
        if not item.is_dir():
            files.add(key)
        mode = item.external_attr >> 16
        require(stat.S_IFMT(mode) in (0, stat.S_IFDIR if item.is_dir() else stat.S_IFREG),
                "Недопустимая ссылка или специальный файл в IPA.")
        require(not item.is_dir() or item.file_size == 0, "Данные в записи каталога ZIP.")
        require(not (item.flag_bits & 1) and item.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED),
                "Неожиданный формат сжатия или шифрования ZIP.")
        require(item.file_size <= (2 if path == PLIST else 128) * MIB,
                "Слишком большой файл внутри IPA.")
        for part in key.split("/")[2:]:
            require(part not in ("plugins", "watch", "appclips", ".git", "_codesignature")
                    and not part.startswith(".env")
                    and not part.endswith((".app", ".appex", ".xctest", ".mobileprovision",
                                           ".p12", ".pfx", ".p8", ".cer", ".pem", ".key",
                                           ".developerprofile", ".provisionprofile", ".mobileconfig")),
                    "Неожиданное вложение, профиль, ключ или подпись в IPA.")
        if path == EXECUTABLE:
            require(mode & stat.S_IXUSR, "У Jarvis3 нет права на выполнение.")
    require({PLIST, EXECUTABLE}.issubset(archive.namelist()), "Нет Info.plist или Jarvis3.")


def verify(source, bundle_id=BUNDLE_ID):
    """Проверяет все записи ZIP, возвращает SHA-256 исходных байтов без распаковки на диск."""
    require(0 < source.seek(0, 2) <= 512 * MIB, "Недопустимый размер IPA.")
    source.seek(0)
    digest = hashlib.sha256()
    for block in iter(lambda: source.read(MIB), b""):
        digest.update(block)
    try:
        with zipfile.ZipFile(source) as archive:
            check_entries(archive)
            for item in archive.infolist():
                data = archive.read(item)  # Чтение до конца включает проверку CRC.
                require(len(data) == item.file_size, "Повреждена запись ZIP.")
                require(not SECRET.search(data) and not UTF16_KEY.search(data),
                        "Обнаружена возможная утечка ключа.")
                if item.filename == PLIST:
                    verify_info(data, bundle_id)
                elif item.filename == EXECUTABLE:
                    verify_macho(data)
                elif data.startswith(MACH_MAGICS) or item.filename.lower().endswith(".dylib"):
                    require(re.fullmatch(r"Frameworks/libswift[\w.-]+\.dylib", item.filename[len(APP):]),
                            "Обнаружен посторонний Mach-O в IPA.")
    except (zipfile.BadZipFile, zlib.error, NotImplementedError, EOFError, struct.error,
            UnicodeError, RuntimeError) as exc:
        raise ValueError("Повреждение ZIP или неподдерживаемый формат IPA.") from exc
    return digest.hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path, help="Путь к Jarvis4-unsigned.ipa")
    parser.add_argument("--bundle-id", default=BUNDLE_ID, help="Ожидаемый ID приложения")
    options = parser.parse_args(argv)
    try:
        with options.ipa.open("rb") as source:
            digest = verify(source, options.bundle_id)
    except (ValueError, OSError) as exc:
        reason = "Не удалось открыть или прочитать файл." if isinstance(exc, OSError) else str(exc)
        print(f"Проверка IPA не пройдена. {reason}", file=sys.stderr)
        return 1
    print("Структура IPA для iPhone проверена. Подпись и запуск не проверялись.")
    print(f"SHA-256 {digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
