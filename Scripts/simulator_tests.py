"""Run XCUITests on a disposable iPhone 16 or the caller's explicit simulator."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid
from contextlib import contextmanager

ROOT = Path(__file__).resolve().parents[1]
IPHONE = "com.apple.CoreSimulator.SimDeviceType.iPhone-"
DEVICE_TYPE = IPHONE + "16"
IOS = "com.apple.CoreSimulator.SimRuntime.iOS-"


def output(*args):
    return subprocess.run(args, check=True, text=True, stdout=subprocess.PIPE,
                          timeout=120).stdout.strip()


def runtimes(inventory):
    versions = {}
    for item in inventory["runtimes"]:
        identifier = item["identifier"]
        version = item.get("version", "")
        if (identifier.startswith(IOS) and item.get("isAvailable") is True
                and re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", version)):
            parts = tuple(map(int, version.split(".")))
            if parts[0] >= 26:
                versions[identifier] = (parts, item)
    return versions


def choose_runtime(inventory):
    if not any(d["identifier"] == DEVICE_TYPE for d in inventory["devicetypes"]):
        raise ValueError("В Xcode нет профиля iPhone 16.")
    choices = []
    for identifier, (version, item) in runtimes(inventory).items():
        profiles = item.get("supportedDeviceTypes")
        if profiles is None or any(p["identifier"] == DEVICE_TYPE for p in profiles):
            choices.append((version, identifier))
    if not choices:
        raise ValueError("В Xcode установите iOS Simulator 26+ с поддержкой iPhone 16.")
    return max(choices)[1]


def udid(value):
    parsed = str(uuid.UUID(value))
    if parsed != value.lower():
        raise ValueError("Нужен UDID симулятора в формате UUID.")
    return parsed.upper()


@contextmanager
def simulator(requested):
    inventory = json.loads(output("xcrun", "simctl", "list", "-j"))
    existing = {d["udid"].upper(): (runtime, d)
                for runtime, devices in inventory["devices"].items() for d in devices}
    if requested is not None:
        selected = udid(requested)
        runtime, device = existing.get(selected, (None, {}))
        if (runtime not in runtimes(inventory) or device.get("isAvailable") is not True
                or not device.get("deviceTypeIdentifier", "").startswith(IPHONE)):
            raise ValueError("SIMULATOR_ID должен указывать на доступный iPhone с iOS 26+.")
        yield selected
        return

    runtime = choose_runtime(inventory)
    name = "Jarvis3-" + uuid.uuid4().hex[:12]
    print(f"Создаю чистый симулятор iPhone 16 ({runtime}).", flush=True)
    owned = udid(output("xcrun", "simctl", "create", name, DEVICE_TYPE, runtime))
    if owned in existing:
        raise ValueError("simctl вернул UDID существующего устройства. Тесты отменены.")
    try:
        yield owned
    finally:
        # A failed build can leave the simulator shut down already.
        try:
            subprocess.run(["xcrun", "simctl", "shutdown", owned], check=False,
                           stderr=subprocess.DEVNULL, timeout=60)
        finally:
            subprocess.run(["xcrun", "simctl", "delete", owned], check=True, timeout=60)


def test_count(folder):
    pattern = re.compile(r"^\s*(?:@\w+\s+)*func\s+test\w+\s*\(\s*\)", re.MULTILINE)
    count = sum(len(pattern.findall(path.read_text(encoding="utf-8")))
                for path in folder.rglob("*.swift"))
    if count == 0:
        raise ValueError("В Tests/UITests не найдено ни одного теста XCTest.")
    return count


def check_summary(summary, minimum):
    if not isinstance(summary, dict) or any(
        type(summary.get(k)) is not int
        for k in ("passedTests", "failedTests", "skippedTests", "totalTestCount")
    ):
        raise ValueError("Неполная сводка xcresulttool. Откройте .xcresult в Xcode.")
    passed = summary["passedTests"]
    if (summary.get("result") not in ("Passed", "Success", "SUCCESS")
            or passed < minimum or summary["totalTestCount"] != passed
            or summary["failedTests"] != 0 or summary["skippedTests"] != 0
            or summary.get("expectedFailures", 0) != 0):
        raise ValueError(f"Требуется не менее {minimum} успешных UI-тестов без пропусков "
                         f"и ошибок. Пройдено {passed} из {summary['totalTestCount']}.")
    print(f"UI-тесты пройдены ({passed}).")


def run(root, requested):
    minimum = test_count(root / "Tests/UITests")
    build = root / "build"
    build.mkdir(exist_ok=True)
    bundle = build / f"JarvisUITests-{uuid.uuid4().hex}.xcresult"
    with simulator(requested) as selected:
        print(f"Результаты UI-тестов будут в {bundle}", flush=True)
        command = [
            "xcodebuild", "-project", "Jarvis3.xcodeproj", "-scheme", "Jarvis3",
            "-derivedDataPath", str(build / "Derived"),
            "-destination", f"platform=iOS Simulator,id={selected}",
            "-configuration", "Debug",
        ]
        action = "test"
        budget = 1800
        if requested is None:
            # Compile once while the disposable simulator is shut down. Keep the
            # same destination and products for the test action. Never retry a failure.
            print("Собираю приложение и UI-тесты до загрузки симулятора.", flush=True)
            started = time.monotonic()
            subprocess.run(command + ["build-for-testing"], cwd=root, check=True, timeout=budget)
            budget = max(1, budget - (time.monotonic() - started))
            print("Ожидаю завершения первой загрузки симулятора.", flush=True)
            subprocess.run(["xcrun", "simctl", "bootstatus", selected, "-b"],
                           check=True, timeout=360)
            # bootstatus confirms boot, not XCTest's Accessibility connection.
            action = "test-without-building"
        print(f"Запускаю XCTest ({action}). Требуется не менее {minimum} тестов.", flush=True)
        subprocess.run(command + [
            "-resultBundlePath", str(bundle),
            "-parallel-testing-enabled", "NO", action,
        ], cwd=root, check=True, timeout=budget)
        data = output("xcrun", "xcresulttool", "get", "test-results", "summary",
                      "--path", str(bundle))
        check_summary(json.loads(data), minimum)


if __name__ == "__main__":
    if sys.platform != "darwin":
        sys.exit("Для запуска симулятора требуются macOS и Xcode 26+.")
    try:
        run(ROOT, os.environ.get("SIMULATOR_ID"))
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"Проверка UI прервана. {error}")
