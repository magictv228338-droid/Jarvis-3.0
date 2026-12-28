#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift --version
swift test
bash Scripts/controller.sh
swiftc -frontend -parse -swift-version 5 -enable-bare-slash-regex App/*.swift Core/*/*.swift CoreIOS/*/*.swift Features/*/*.swift Integrations/*.swift Tests/*/*.swift
python3 Scripts/validate.py
for script in Scripts/*.sh; do bash -n "$script"; done
python3 -B -m unittest discover -s Tests/BuildTests
