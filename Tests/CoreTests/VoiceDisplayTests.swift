import XCTest

@testable import JarvisCore

final class VoiceDisplayTests: XCTestCase {
  func testThreeModesForEveryOutput() {
    XCTAssertEqual(VoiceDisplayMode.allCases.count, 3)
    for output in VoiceOutput.allCases {
      XCTAssertFalse(VoiceDisplayMode.voiceOnly.usesCircle(on: output))
      XCTAssertTrue(VoiceDisplayMode.circle.usesCircle(on: output))
      XCTAssertEqual(
        VoiceDisplayMode.automatic.usesCircle(on: output),
        [.unknown, .speaker, .external].contains(output))
    }
  }
  func testAutomaticRoutesDoNotFlashOnTemporaryEmptyOutput() {
    var r = VoiceRouting()
    XCTAssertFalse(r.change(to: .speaker))
    XCTAssertFalse(r.change(to: .bluetooth))
    XCTAssertFalse(r.change(to: .unknown))
    XCTAssertEqual(r.output, .bluetooth)
    XCTAssertFalse(r.change(to: .headphones))
    XCTAssertTrue(r.change(to: .speaker))
    XCTAssertEqual(r.output, .speaker)
    XCTAssertFalse(r.change(to: .usb))
    XCTAssertTrue(r.change(to: .unknown, disconnected: true))
    XCTAssertEqual(r.output, .unknown)
  }
  func testStoredChoiceAndUpgrade() throws {
    let suite = UUID().uuidString
    let d = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { d.removePersistentDomain(forName: suite) }
    XCTAssertEqual(VoiceDisplayMode.saved(in: d), .voiceOnly)
    for mode in VoiceDisplayMode.allCases {
      d.set(mode.rawValue, forKey: VoiceDisplayMode.storageKey)
      XCTAssertEqual(VoiceDisplayMode.saved(in: d), mode)
    }
    d.set("invalid", forKey: VoiceDisplayMode.storageKey)
    XCTAssertEqual(VoiceDisplayMode.saved(in: d), .voiceOnly)
  }
}
