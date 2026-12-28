import XCTest

@testable import JarvisCore

final class AudioTests: XCTestCase {
  func testSessionContextIsTransient() throws {
    let turns = (0...3).map { GroqTurn(question: "фраза_" + String($0), answer: "ответ") }
    let request = try GroqProvider.request(
      .question("текущий", context: turns), key: GroqConfig.keyPrefix + UUID().uuidString,
      short: true)
    let raw = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
    XCTAssertFalse(raw.contains("фраза_1"))
    XCTAssertTrue(raw.contains("фраза_2"))
    XCTAssertTrue(raw.contains("фраза_3"))
    XCTAssertFalse(raw.contains("audio"))
    XCTAssertFalse(raw.contains("base64"))
  }
  func testLimits() async throws {
    let budget = RequestBudget(persist: false)
    for dayPart in 0..<10 {
      let now = Double(dayPart * 61)
      for _ in 0..<10 { try await budget.reserve(now: now) }
      do {
        try await budget.reserve(now: now)
        XCTFail()
      } catch { XCTAssertEqual(error as? ServiceError, .quota) }
    }
    do {
      try await budget.reserve(now: 700)
      XCTFail()
    } catch { XCTAssertEqual(error as? ServiceError, .quota) }
    try await budget.reserve(now: 86401)
  }
}

extension AudioTests {
  func testInterruptOnlyWithDistinctCue() {
    let normal = PlaybackCue(saying: "Могу рассказать подробнее.")
    for text in ["Стоп!", "Джарвис", "Jarvis, стоп."] { XCTAssertTrue(normal.accepts(text)) }
    for text in ["", "стопка", "включи фонарик", "Джарвис, позвони", "Скажи стоп"] {
      XCTAssertFalse(normal.accepts(text))
    }
    let echo = PlaybackCue(saying: "Скажите Джарвис или стоп.")
    for text in ["стоп", "Jarvis", "Джарвис стоп"] { XCTAssertFalse(echo.accepts(text)) }
  }

  func testUnicodeBoundaryAndMutedText() {
    var q = SpeechQueue()
    q.append("Маи", final: false)
    q.append("Маи\u{306}. ", final: false)
    XCTAssertEqual(q.take(), "Май.")
    q.append("Май. Начало", final: false)
    q.discard()
    q.discard(through: "Май. Начало. Пропустить. ")
    q.append("Май. Начало. Пропустить. Дальше", final: true)
    XCTAssertEqual(q.take(), "Дальше")
    XCTAssertNil(q.take())
  }
}
