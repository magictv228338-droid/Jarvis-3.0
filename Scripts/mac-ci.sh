#!/bin/bash
# Local builds run UI tests inline. Actions runs them in a dedicated mandatory step.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Требуются macOS и Xcode 26+" >&2; exit 2; }
xcodebuild -version
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
[[ "${sdk%%.*}" -ge 26 ]] || { echo "Нужен iOS SDK 26+" >&2; exit 2; }
export MACOSX_DEPLOYMENT_TARGET=14.0
bash Scripts/check.sh
plutil -lint App/Info.plist Jarvis3.xcodeproj/project.pbxproj
xcodebuild -list -project Jarvis3.xcodeproj
if [[ "${JARVIS_SEPARATE_UI:-0}" != 1 ]]; then
  python3 -B Scripts/simulator_tests.py
fi
bash Scripts/package-ipa.sh
