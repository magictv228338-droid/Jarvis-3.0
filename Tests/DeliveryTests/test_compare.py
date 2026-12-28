import json
from pathlib import Path
import tempfile
import unittest

from Scripts.compare_versions import compare, digest, LABELS


class ComparisonTests(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.cloud, self.pc = Path(d.name) / "Облако", Path(d.name) / "Копия ПК"
        for root in [self.cloud, self.pc]:
            (root / "Scripts").mkdir(parents=True)
            (root / "Jarvis3.xcodeproj").mkdir()
            (root / "Jarvis3.xcodeproj/project.pbxproj").write_bytes(b"fixture")

    def test_both_branches_and_deletions_are_preserved(self):
        cases = [
            ("a", "v1", "v2", 0), ("b", "v2", "custom", 2), ("c", "v1", "custom", 1),
            ("d", "v2", "v2", 3), ("e", "v1", None, 2), ("f", None, "v1", 2),
            ("g", "new", None, 0), ("h", "new", "custom", 2),
        ]
        before = {}
        for name, new, pc, _ in cases:
            base = self.cloud / name
            if name not in "gh":
                base.write_bytes(("v2" if name == "a" else "v1").encode())
                before[name] = digest(self.cloud.resolve(), name)
                base.unlink()
            if new is not None:
                base.write_bytes(new.encode())
            if pc is not None:
                (self.pc / name).write_bytes(pc.encode())
        (self.cloud / "Scripts/base_v36.json").write_text(json.dumps({"files": before}))
        (self.cloud / "Scripts/public_files.json").write_text(json.dumps([x[0] for x in cases]))
        current = {f: f.read_bytes() for f in self.pc.rglob("*") if f.is_file()}
        result = compare(self.cloud, self.pc)
        for name, _, _, number in cases:
            self.assertIn(name, result[LABELS[number]])
        self.assertEqual(current, {f: f.read_bytes() for f in self.pc.rglob("*") if f.is_file()})

    def test_crlf_differs_only_for_binary_files(self):
        for name in ["A.swift", "B.png"]:
            (self.cloud / name).write_bytes(b"test\n")
            (self.pc / name).write_bytes(b"test\r\n")
            self.assertEqual(digest(self.pc.resolve(), name) == digest(self.cloud.resolve(), name),
                             name.endswith(".swift"))

    def test_refuse_parent_reference_and_identical_inputs(self):
        for name in ["../file", "/tmp/file", "C:\\file", "a/../../../secret"]:
            with self.assertRaises(ValueError):
                digest(self.pc.resolve(), name)
        with self.assertRaises(ValueError):
            compare(self.pc, self.pc)
