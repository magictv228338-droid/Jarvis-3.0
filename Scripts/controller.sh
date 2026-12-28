#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -typecheck -D VERIFY_OBSERVATION -parse-as-library -swift-version 5 -enable-bare-slash-regex Core/*/*.swift \
    Features/Assistant/Assistant.swift Tests/Integration/Controller.swift
swiftc -parse-as-library -swift-version 5 -enable-bare-slash-regex Core/*/*.swift \
    Features/Assistant/Assistant.swift Tests/Integration/Controller.swift -o .build/controller-tests
.build/controller-tests
