#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "Нужна macOS." >&2; exit 2; }
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
[[ "${sdk%%.*}" -ge 26 ]] || { echo "Нужен iOS SDK 26+" >&2; exit 2; }
mkdir -p out
dir=$(mktemp -d "$PWD/build-ipa.XXXXXXXX")
trap 'if [[ "$dir" == "$PWD"/build-ipa.* ]]; then /bin/rm -rf -- "$dir"; fi' EXIT
xcodebuild -project Jarvis3.xcodeproj -scheme Jarvis3 -configuration Release \
  -derivedDataPath "$dir/Derived" -destination 'generic/platform=iOS' -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ENABLE_DEBUG_DYLIB=NO ARCHS=arm64 build
app="$dir/Derived/Build/Products/Release-iphoneos/Jarvis3.app"
test -x "$app/Jarvis3"
# Apple's lipo treats every argument after -verify_arch as an architecture.
xcrun lipo "$app/Jarvis3" -verify_arch arm64
plutil -lint "$app/Info.plist"
test "$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")" = 4.0.0
test "$(plutil -extract CFBundleVersion raw "$app/Info.plist")" = 2
test ! -f "$app/embedded.mobileprovision"
mkdir -p "$dir/Payload"
ditto "$app" "$dir/Payload/Jarvis3.app"
(cd "$dir" && ditto -c -k --norsrc --keepParent Payload Jarvis4-unsigned.ipa)
unzip -tq "$dir/Jarvis4-unsigned.ipa"
unzip -Z1 "$dir/Jarvis4-unsigned.ipa" | grep -Fx 'Payload/Jarvis3.app/Jarvis3'
python3 -B Scripts/verify_ipa.py "$dir/Jarvis4-unsigned.ipa" \
  --bundle-id "${JARVIS_BUNDLE_ID:-app.personal.jarvis3.voice}"
if [[ ! -s "$app/Metadata.appintents/extract.actionsdata" ]]; then
  echo "Проверьте извлечение App Intents вручную. Не найден Metadata.appintents/extract.actionsdata." >&2
fi
mv "$dir/Jarvis4-unsigned.ipa" out/Jarvis4-unsigned.ipa
shasum -a 256 out/Jarvis4-unsigned.ipa > "$dir/checksum"
mv "$dir/checksum" out/Jarvis4-unsigned.ipa.sha256
shasum -a 256 -c out/Jarvis4-unsigned.ipa.sha256
cat out/Jarvis4-unsigned.ipa.sha256
