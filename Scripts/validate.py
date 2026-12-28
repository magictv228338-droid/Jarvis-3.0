"""Portable structural checks. Only Xcode checks SDK types, signing and builds."""
import pathlib, plistlib, re, xml.etree.ElementTree as ET
root = pathlib.Path(__file__).resolve().parents[1]
project = root / "Jarvis3.xcodeproj"
raw = (project / "project.pbxproj").read_text()
scheme = ET.parse(project / "xcshareddata/xcschemes/Jarvis3.xcscheme")
for ref in scheme.findall(".//BuildableReference"):
    assert ref.attrib["BlueprintIdentifier"] + " = {" in raw
    assert "path = " + ref.attrib["BuildableName"] + ";" in raw
assert raw.count("isa = PBXNativeTarget;") == 2
assert "IPHONEOS_DEPLOYMENT_TARGET = 26.0;" in raw
assert "PRODUCT_BUNDLE_IDENTIFIER = app.personal.jarvis3.voice;" in raw
assert "DEVELOPMENT_TEAM" not in raw
for dirname in ["App","Core","CoreIOS","Features","Integrations","Tests/UITests"]:
    assert "path = " + dirname + ";" in raw
    assert any((root / dirname).rglob("*.swift"))
info = plistlib.loads((root / "App/Info.plist").read_bytes())
for name in ["Microphone","SpeechRecognition","CalendarsFullAccess","CalendarsWriteOnlyAccess","RemindersFullAccess","AlarmKit"]:
    assert info["NS"+name+"UsageDescription"]
assert "UIBackgroundModes" not in info
assert info["CFBundleURLTypes"][0]["CFBundleURLSchemes"] == ["jarvis3"]
for dirname in ["Core","CoreIOS","Integrations","App","Features","Tests"]:
    for file in (root / dirname).rglob("*.swift"):
        text = file.read_text()
        assert not re.search(r"gsk_[a-zA-Z0-9_-]{18,}|A[I]za[\w-]{25,}|[?&](key|access_token)=|-----BEGIN .*PRIVATE[ ]KEY", text), file
        if dirname != "Tests":
            assert not re.search(r"\b(print|debugPrint|NSLog|dump)\(",text), file
print("Project references, scheme, Info.plist and source scan OK")
# Architectural invariants for the text-only system action. The real runtime
# and Siri presentation are tested separately in Tests/DEVICE.md.
launch = (root / "Integrations/Launch.swift").read_text()
in_place = launch.split("struct AskJarvisInPlace:", 1)[1].split("struct ListenJarvis:", 1)[0]
assert "supportedModes: IntentModes = .background" in in_place
assert ".requiresLocalDeviceAuthentication" in in_place
assert "systemReply(to:" in in_place
for forbidden in (".foreground", "continueInForeground", "Activation.shared", ".listen(", ".startDialogue("):
    assert forbidden not in in_place
reply = (root / "Features/Assistant/Assistant.swift").read_text().split("func systemReply(", 1)[1]
for forbidden in ("UIApplication.shared", ".open(", "short.", "capture()", "listen()", "queueSpeech(", "Activation.shared"):
    assert forbidden not in reply
print("Background phrase entry point OK")
# Xcode compiles the single-size icon for the iPhone app in both configurations.
import json, struct
assert raw.count("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;") == 2
icons = root / "App/Assets.xcassets/AppIcon.appiconset"
[icon] = json.loads((icons / "Contents.json").read_text())["images"]
assert icon["platform"] == "ios" and icon["size"] == "1024x1024"
png = (icons / icon["filename"]).read_bytes()
assert png.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
assert struct.unpack(">IIBB", png[16:26]) == (1024, 1024, 8, 2)
print("iPhone icon 1024x1024 RGB OK")
