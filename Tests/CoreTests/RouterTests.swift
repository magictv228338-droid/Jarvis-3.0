import XCTest

@testable import JarvisCore

final class RouterTests: XCTestCase {
  func testCalendar() throws {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Moscow"))
    let now = try XCTUnwrap(
      c.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 1, minute: 34)))
    let r = Router(now: now, calendar: c)
    let d = try XCTUnwrap(
      c.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 10, minute: 0)))
    XCTAssertEqual(
      r.parse("Напомни завтра в 10:00 сделать домашку"), .reminder("сделать домашку", d))
    XCTAssertEqual(r.parse("Событие 29.12.2026 в 10:00 на 30 минут Урок"), .event("Урок", d, 30))
    XCTAssertEqual(r.parse("Поставь будильник завтра на 10:00"), .alarm(d))
    for bad in ["завтра в десять", "сегодня в 01:00", "завтра в 25:00", "31.02.2027 в 10:00"] {
      guard case .clarify = r.parse("Напомни " + bad + " сделать домашку") else {
        return XCTFail(bad)
      }
    }
  }
  func testTimer() {
    let r = Router()
    XCTAssertEqual(r.parse("Поставь таймер на 5 минут"), .timer(300))
    XCTAssertEqual(r.parse("Отмени таймер"), .cancelTimer)
    for t in ["0", "-1", "1500", String(repeating: "9", count: 40)] {
      guard case .clarify = r.parse("Таймер на " + t + " минут") else { return XCTFail(t) }
    }
  }
  func testLocal() {
    let r = Router()
    XCTAssertEqual(r.parse("Два плюс два"), .answer("4"))
    XCTAssertEqual(r.parse("3,5 * 2"), .answer("7"))
    XCTAssertEqual(r.parse("3 / 0"), .clarify("На ноль делить нельзя."))
    XCTAssertEqual(r.parse("Заметка Хлеб"), .note("Хлеб"))
    XCTAssertEqual(r.parse("Открой Twitch"), .twitch)
    XCTAssertNotEqual(r.parse("Открой Twitch.evil"), .twitch)
    XCTAssertEqual(r.parse("выключи город"), .unknown)
    XCTAssertFalse(Router.safe("A\u{202e}B"))
  }
}
