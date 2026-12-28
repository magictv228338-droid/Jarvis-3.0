#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -O -parse-as-library -swift-version 5 -enable-bare-slash-regex -I CSQLite Core/*/*.swift Tests/Benchmarks/Stream.swift -o .build/stream-bench
.build/stream-bench
