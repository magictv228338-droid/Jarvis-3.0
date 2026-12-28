import XCTest

@testable import JarvisCore

final class LocalCalculationsTests: XCTestCase {
  func testInterestAndMoney() {
    check("Сколько будет 12,5 процентов от 800", "100")
    check("Сколько процентов составляет 25 из 200?", "12,5%")
    check("Джарвис, скидка 15% от 1 200 рублей", "К оплате 1020 ₽. Экономия 180 ₽.")
    check("Чаевые 10 % от 10,05", "Чаевые 1,01 ₽. Всего 11,06 ₽.")
    check("Скидка 100 процентов от 9,99", "К оплате 0 ₽. Экономия 9,99 ₽.")
    check("Подели счет 101,99 ₽ на 3 человека", "По 33,99 ₽ с человека. Остаток 0,02 ₽.")
    check("Раздели счёт 1050 на троих", "По 350 ₽ с человека.")
    check("Раздели счёт 0,01 на 2", "По 0 ₽ с человека. Остаток 0,01 ₽.")
  }

  func testUnitConversion() {
    check("Переведи 1,5 километра в метры", "1500 м")
    check("Джарвис, 10 дюймов в см", "25,4 см")
    check("2,5 кг в граммы", "2500 г")
    check("90 минут в часах", "1,5 ч")
    check("Сколько будет 3 дня в часах", "72 ч")
    check("Переведи 2.5 л в мл", "2500 мл")
    check("Переведи минус 40 градусов Цельсия в Фаренгейты", "−40 °F")
    check("32°F в °C", "0 °C")
    check("100 °С в °Ф", "212 °F")
    check("120 с в минуты", "2 мин")
    check("100 C в F", "212 °F")
    check("−459,67 °F в °C", "−273,15 °C")
  }

  func testRejectInvalidOrIncompatible() {
    for s in [
      "Сколько процентов 5 от 0", "Скидка 110% от 100", "Чаевые 1% от 0,025",
      "Подели счет 15 на 0", "Переведи 2 кг в метры", "Минус 280 °C в °F",
      "Переведи 1 км в кг", "1 час в градусы",
    ] {
      guard case .clarify = Router().parse(s) else { return XCTFail(s) }
    }
  }

  func testNoInterference() {
    let r = Router()
    XCTAssertEqual(r.parse("Переведи на английский 3 кг в день"), .tool(.translate("3 кг в день")))
    XCTAssertEqual(r.parse("Переведи 5 минут в пути"), .tool(.translate("5 минут в пути")))
    XCTAssertEqual(r.parse("Переведи я буду в 5"), .tool(.translate("я буду в 5")))
    XCTAssertEqual(r.parse("Вопрос 12 процентов от 50"), .question("12 процентов от 50"))
    XCTAssertEqual(r.parse("Заметка 1 кг в граммах"), .note("1 кг в граммах"))
    XCTAssertEqual(r.parse("Таймер на 5 минут"), .timer(300))
    XCTAssertEqual(r.parse("2 + 3 * 4"), .answer("14"))
    for s in [
      "переведи на английский 1 кг в граммы", "5 м в см затем открой камеру",
      "1,2,3 л в мл", "1e10 кг в г", "99% от 10 https://example.org",
    ] {
      XCTAssertNil(LocalCalculations.parse(s))
    }
  }

  private func check(
    _ input: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(Router().parse(input), .answer(expected), input, file: file, line: line)
    XCTAssertEqual(QuickCommand.parse(input), .reply(expected), input, file: file, line: line)
  }
}
