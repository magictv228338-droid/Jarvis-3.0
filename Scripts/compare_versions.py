#!/usr/bin/env python3
"""Сравнить исходники с другой копией, не изменяя ни одного проекта."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import sys

ROOT = Path(__file__).resolve().parents[1]
LABELS = ("Из облака", "Сохранить на ПК", "Сравнить вручную", "Совпадают")


def digest(root, name):
    rel = PurePosixPath(name)
    if rel.is_absolute() or str(rel) != name or ".." in rel.parts or ":" in name or "\\" in name:
        raise ValueError("Недопустимый путь в перечне файлов.")
    file = root / rel
    if file.resolve() != file or file.is_symlink():
        raise ValueError(f"Обнаружена ссылка вместо файла {name}.")
    if not file.exists():
        return None
    if not file.is_file() or file.stat().st_size > 8 * 1024 * 1024:
        raise ValueError(f"Проверьте тип и размер файла {name}.")
    data = file.read_bytes()
    if file.suffix != ".png":
        data = data.replace(b"\r\n", b"\n")
    return hashlib.sha256(data).hexdigest()


def compare(cloud, other):
    cloud, other = cloud.resolve(strict=True), other.resolve(strict=True)
    if cloud == other:
        raise ValueError("Выбрана та же папка. Укажите вторую копию проекта.")
    if not (other / "Jarvis3.xcodeproj/project.pbxproj").is_file():
        if (other / "project.yml").is_file() and (other / "Jarvis.swift").is_file():
            raise ValueError("Похоже на JarvisTest 2.0. У него другая структура. См. MERGE.md.")
        raise ValueError("Нужен каталог Jarvis3 с Jarvis3.xcodeproj внутри.")
    baseline = json.loads((cloud / "Scripts/base_v36.json").read_text(encoding="utf-8"))["files"]
    current = json.loads((cloud / "Scripts/public_files.json").read_text(encoding="utf-8"))
    groups = {label: [] for label in LABELS}
    for name in sorted(set(baseline).union(current)):
        before = baseline.get(name)
        new, pc = digest(cloud, name), digest(other, name)
        if new == pc:
            label = LABELS[3]
        elif new is None or (before is not None and pc is None):
            label = LABELS[2]
        elif before == pc:
            label = LABELS[0]
        elif before == new:
            label = LABELS[1]
        else:
            label = LABELS[2]
        groups[label].append(name)
    return groups


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("other", type=Path, help="Папка Jarvis3 со второй версией")
    groups = compare(ROOT, parser.parse_args().other)
    print("Сравнение известных файлов с базой Library v36. Папки не изменялись.")
    print("Если ваша копия происходит от другой базы, проверьте все отличия вручную.")
    for label, names in groups.items():
        print(f"\n{label} — {len(names)}")
        if label != LABELS[-1]:
            for name in names:
                print("  " + name)
    print("\nНовые файлы только на ПК и личные данные в отчёт не входят. См. MERGE.md.")
    return 1 if groups[LABELS[2]] else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"Сравнение остановлено. {error}")
