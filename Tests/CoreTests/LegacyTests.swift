import XCTest

@testable import JarvisCore

final class LegacyTests: XCTestCase {
  func testMemoryAliases() throws {
    let r = Router()
    XCTAssertEqual(r.parse("Джарвис, запомни, что я люблю чай"), .remember("я люблю чай"))
    XCTAssertEqual(r.parse("Создай заметку: Кофе"), .note("Кофе"))
    XCTAssertEqual(r.parse("Запиши в заметки, купить кофе"), .note("купить кофе"))
    XCTAssertEqual(
      r.parse("Добавь напоминание без срока купить хлеб"), .undatedReminder("купить хлеб"))
    XCTAssertEqual(r.parse("Что ты обо мне помнишь?"), .recall)
    XCTAssertEqual(r.parse("Забудь всё!"), .forget)
    let date = Date().addingTimeInterval(86400)
    let clock = Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: date)!
    XCTAssertEqual(
      r.parse("Напомни мне завтра в 10:00 Сходить в магазин"), .reminder("Сходить в магазин", clock)
    )
  }
  func testBackupCompatibility() throws {
    var m = Memory()
    m.entries = [Entry(text: "Старая заметка")]
    let bytes = try m.encode()
    XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("\"fact\""))
    XCTAssertTrue(try Memory.decode(bytes).facts.isEmpty)
    m.entries.append(Entry(text: "Чай", fact: true))
    XCTAssertEqual(try Memory.decode(m.encode()).facts.count, 1)
  }
  func testMathGrammar() {
    let r = Router()
    XCTAssertEqual(r.parse("Сколько будет (2 плюс 3) умножить на 4"), .answer("20"))
    XCTAssertEqual(r.parse("Вычисли 2+3*4"), .answer("14"))
    XCTAssertEqual(r.parse("Посчитай: 3,5 х 2 минус один"), .answer("6"))
    XCTAssertEqual(r.parse("2/(1-1)"), .clarify("На ноль делить нельзя."))
    for line in [
      "Вычисли 2(3)", "Вычисли 1 2", "Посчитай: 2+open()",
      "Вычисли " + String(repeating: "(", count: 45) + "7",
    ] {
      guard case .clarify = r.parse(line) else { return XCTFail(line) }
    }
  }
}
