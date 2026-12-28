"""Portable CLI simulations. Never create an Apple device or invoke Xcode here."""
import contextlib
import io
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from Scripts import simulator_tests as sim


OLD = "00000000-0000-0000-0000-00000000000A"
NEW = "00000000-0000-0000-0000-00000000000B"
RUNTIME = sim.IOS + "26-10"
SUCCESS = dict(result="Passed", passedTests=4, totalTestCount=4, failedTests=0, skippedTests=0)


class SimulatorTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)
        self.root = Path(self.home.name) / "Проект Jarvis"
        self.folder = self.root / "Tests/UITests"
        self.folder.mkdir(parents=True)
        for i in range(2):
            (self.folder / f"{i}.swift").write_text(
                f"@MainActor func testA{i}() throws {{}}\n    func testB{i}() {{}}\n"
                "// func testCommentedOut() {}\nfunc helper() {}\n", encoding="utf-8")
        self.device = dict(udid=OLD, isAvailable=True, deviceTypeIdentifier=sim.DEVICE_TYPE)
        self.inventory = dict(
            devicetypes=[dict(identifier=sim.DEVICE_TYPE)],
            devices={RUNTIME: [self.device]},
            runtimes=[
                dict(identifier=RUNTIME, version="26.10", isAvailable=True,
                     supportedDeviceTypes=[dict(identifier=sim.DEVICE_TYPE)]),
                dict(identifier=sim.IOS+"26-9", version="26.9", isAvailable=True),
                dict(identifier=sim.IOS+"18-6", version="18.6", isAvailable=True),
                dict(identifier=sim.IOS+"27-0", version="27.0", isAvailable=False),
                dict(identifier=sim.IOS+"27-1", version="27.1", isAvailable=True,
                     supportedDeviceTypes=[dict(identifier=sim.IPHONE+"17")]),
                dict(identifier="com.apple.CoreSimulator.SimRuntime.tvOS-27-0",
                     version="27.0", isAvailable=True),
            ])
        self.calls = []
        self.new = NEW
        self.summary = SUCCESS.copy()
        self.fail_at = None
        self.enterContextCompat(patch.object(sim.subprocess, "run", side_effect=self.cli))
        self.enterContextCompat(contextlib.redirect_stdout(io.StringIO()))

    def enterContextCompat(self, manager):
        manager.__enter__()
        self.addCleanup(manager.__exit__, None, None, None)

    def cli(self, args, **kwargs):
        args = list(args)
        self.calls.append(args)
        self.assertNotIn("shell", kwargs)
        self.assertGreater(kwargs["timeout"], 0)
        if args[0] == "xcodebuild":
            self.assertTrue(kwargs["check"])
            self.assertEqual(kwargs["cwd"], self.root)
            if args[-1] == "build-for-testing":
                self.assertNotIn("-resultBundlePath", args)
                self.assertIn("platform=iOS Simulator,id="+NEW, args)
                if self.fail_at == "compile":
                    raise subprocess.CalledProcessError(65, args)
                return subprocess.CompletedProcess(args, 0)
            expected = "test" if "platform=iOS Simulator,id="+OLD in args else "test-without-building"
            self.assertEqual(args[-1], expected)
            if self.fail_at == "test":
                raise subprocess.CalledProcessError(65, args)
            return subprocess.CompletedProcess(args, 0)
        if args == ["xcrun", "simctl", "list", "-j"]:
            stdout = json.dumps(self.inventory)
        elif args[:3] == ["xcrun", "simctl", "create"]:
            self.assertEqual(args[4:], [sim.DEVICE_TYPE, RUNTIME])
            self.assertTrue(args[3].startswith("Jarvis3-"))
            if self.fail_at == "create":
                raise subprocess.CalledProcessError(1, args)
            stdout = self.new + "\n"
        elif args[:5] == ["xcrun", "xcresulttool", "get", "test-results", "summary"]:
            build = self.calls[-2]
            self.assertEqual(args[5:], ["--path", build[build.index("-resultBundlePath")+1]])
            stdout = json.dumps(self.summary)
        elif args == ["xcrun", "simctl", "bootstatus", NEW, "-b"]:
            self.assertTrue(kwargs["check"])
            if self.fail_at == "boot":
                raise subprocess.TimeoutExpired(args, 360)
            stdout = ""
        elif args in (["xcrun", "simctl", "shutdown", NEW], ["xcrun", "simctl", "delete", NEW]):
            if self.fail_at == args[2]:
                raise subprocess.TimeoutExpired(args, 60)
            stdout = ""
        else:
            self.fail(f"Unexpected command {args!r}")
        return subprocess.CompletedProcess(args, 0, stdout=stdout)

    def test_waits_for_clean_boot_and_cleans_up_on_timeout(self):
        self.fail_at = "boot"
        with self.assertRaises(subprocess.TimeoutExpired):
            sim.run(self.root, None)
        self.assertEqual(self.calls[-3:], [
            ["xcrun", "simctl", "bootstatus", NEW, "-b"],
            ["xcrun", "simctl", "shutdown", NEW],
            ["xcrun", "simctl", "delete", NEW]])
        self.assertEqual([c[-1] for c in self.calls if c[0] == "xcodebuild"], ["build-for-testing"])

    def test_compile_precedes_boot_and_executes_exact_same_products_once(self):
        sim.run(self.root, None)
        compile_cmd, boot, test_cmd = self.calls[2:5]
        self.assertEqual(compile_cmd[-1], "build-for-testing")
        self.assertEqual(boot, ["xcrun", "simctl", "bootstatus", NEW, "-b"])
        self.assertEqual(test_cmd[-1], "test-without-building")
        self.assertEqual(len([c for c in self.calls if c[0] == "xcodebuild"]), 2)
        for flag in ("-project", "-scheme", "-destination", "-configuration", "-derivedDataPath"):
            self.assertEqual(compile_cmd[compile_cmd.index(flag)+1],
                             test_cmd[test_cmd.index(flag)+1])
        self.assertEqual(test_cmd[test_cmd.index("-parallel-testing-enabled")+1], "NO")
        self.assertFalse(any("only-testing" in arg or "skip-testing" in arg for arg in test_cmd))

    def test_compile_failure_does_not_boot_or_use_stale_products(self):
        self.fail_at = "compile"
        with self.assertRaises(subprocess.CalledProcessError):
            sim.run(self.root, None)
        self.assertEqual([c[-1] for c in self.calls if c[0] == "xcodebuild"], ["build-for-testing"])
        self.assertFalse(any("bootstatus" in c for c in self.calls))
        self.assertEqual(self.calls[-1], ["xcrun", "simctl", "delete", NEW])

    def test_runner_failure_propagates_once_without_retry_or_summary(self):
        self.fail_at = "test"
        with self.assertRaises(subprocess.CalledProcessError):
            sim.run(self.root, None)
        self.assertEqual([c[-1] for c in self.calls if c[0] == "xcodebuild"],
                         ["build-for-testing", "test-without-building"])
        self.assertFalse(any("xcresulttool" in c for c in self.calls))
        self.assertEqual(self.calls[-1], ["xcrun", "simctl", "delete", NEW])

    def test_selects_newest_compatible_and_uses_unique_results(self):
        self.assertEqual(sim.test_count(self.folder), 4)
        self.assertGreaterEqual(sim.test_count(sim.ROOT / "Tests/UITests"), 4)
        bundles = set()
        for _ in range(2):
            sim.run(self.root, None)
            build = self.calls[-4]
            self.assertIn("platform=iOS Simulator,id="+NEW, build)
            path = Path(build[build.index("-resultBundlePath")+1])
            self.assertEqual(path.parent, self.root / "build")
            self.assertEqual(path.suffix, ".xcresult")
            bundles.add(path)
            self.assertEqual(self.calls[-2:], [
                ["xcrun", "simctl", "shutdown", NEW], ["xcrun", "simctl", "delete", NEW]])
        self.assertEqual(len(bundles), 2)

    def test_valid_explicit_iphone_is_never_deleted_or_reset(self):
        sim.run(self.root, OLD.lower())
        self.assertEqual(len(self.calls), 3)
        self.assertIn("platform=iOS Simulator,id="+OLD, self.calls[1])
        self.fail_at = "test"
        with self.assertRaises(subprocess.CalledProcessError):
            sim.run(self.root, OLD)
        self.assertEqual(len(self.calls), 5)

    def test_invalid_or_unavailable_override_stops_before_xcodebuild(self):
        for requested in ("", "booted", "all", OLD + ",OS=26", NEW):
            with self.assertRaises(ValueError):
                sim.run(self.root, requested)
        self.device["deviceTypeIdentifier"] = "com.apple.CoreSimulator.SimDeviceType.iPad"
        with self.assertRaises(ValueError):
            sim.run(self.root, OLD)
        self.device.update(deviceTypeIdentifier=sim.DEVICE_TYPE, isAvailable=False)
        with self.assertRaises(ValueError):
            sim.run(self.root, OLD)
        self.device["isAvailable"] = True
        self.inventory["devices"] = {sim.IOS+"18-6": [self.device]}
        with self.assertRaises(ValueError):
            sim.run(self.root, OLD)
        self.assertTrue(all(call[2:] == ["list", "-j"] for call in self.calls))

    def test_no_matching_runtime_or_profile_never_creates_anything(self):
        self.inventory["runtimes"] = self.inventory["runtimes"][2:]
        with self.assertRaises(ValueError):
            sim.run(self.root, None)
        self.inventory["devicetypes"] = []
        with self.assertRaises(ValueError):
            sim.run(self.root, None)
        self.assertEqual(len(self.calls), 2)

    def test_creation_errors_never_delete_a_device(self):
        for self.new in (OLD.lower(), "all", "not-a-uuid"):
            with self.assertRaises(ValueError):
                sim.run(self.root, None)
        self.fail_at = "create"
        with self.assertRaises(subprocess.CalledProcessError):
            sim.run(self.root, None)
        self.assertTrue(all(call[2] in ("list", "create") for call in self.calls))

    def test_failed_build_or_cleanup_fails_job_and_attempts_only_own_deletion(self):
        for self.fail_at in ("test", "shutdown", "delete"):
            with self.assertRaises(subprocess.SubprocessError):
                sim.run(self.root, None)
            self.assertEqual(self.calls[-1], ["xcrun", "simctl", "delete", NEW])

    def test_empty_partial_failed_and_skipped_summaries_block_packaging(self):
        for invalid in (
            {}, None, dict(SUCCESS, passedTests=0, totalTestCount=0),
            dict(SUCCESS, passedTests=3, totalTestCount=3), dict(SUCCESS, failedTests=1),
            dict(SUCCESS, skippedTests=1), dict(SUCCESS, expectedFailures=1),
            dict(SUCCESS, result="Failed"), dict(SUCCESS, passedTests="4"),
            dict(SUCCESS, totalTestCount=5), dict(SUCCESS, failedTests=False),
        ):
            self.summary = invalid
            with self.subTest(summary=invalid), self.assertRaises(ValueError):
                sim.run(self.root, None)
            self.assertEqual(self.calls[-1], ["xcrun", "simctl", "delete", NEW])

    def test_source_discovery_stops_when_tests_missing(self):
        with self.assertRaises(ValueError):
            sim.run(self.root / "absent", None)
        self.assertEqual(self.calls, [])
