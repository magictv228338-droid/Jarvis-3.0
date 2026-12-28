import XCTest

@testable import JarvisCore

final class ReminderScheduleTests: XCTestCase {
  func testGregorianDeadlineStaysAtTheSameInstantAcrossTimeZones() throws {
    let deadline = Date(timeIntervalSince1970: 1_798_527_600)
    for identifier in [
      "Europe/Moscow", "Asia/Tokyo", "America/New_York", "Asia/Kathmandu",
      "Europe/London", "Australia/Adelaide", "Pacific/Kiritimati",
    ] {
      let zone = try XCTUnwrap(TimeZone(identifier: identifier))
      let value = ReminderSchedule.components(for: deadline, zone: zone)
      XCTAssertEqual(value.calendar?.identifier, .gregorian)
      XCTAssertEqual(value.timeZone, zone)
      XCTAssertEqual(value.calendar?.timeZone, zone)
      XCTAssertEqual(value.date, deadline, identifier)
      if identifier == "Europe/Moscow" {
        XCTAssertEqual(value.year, 2026)
        XCTAssertEqual(value.month, 12)
        XCTAssertEqual(value.day, 29)
        XCTAssertEqual(value.hour, 10)
        XCTAssertEqual(value.minute, 0)
      }
    }
  }
}
