import XCTest

@testable import JarvisCore

final class QuickCommandTests: XCTestCase {
  func testBackgroundByDefaultWithTextOrHeadphones() {
    for mode in VoiceDisplayMode.allCases {
      for output in VoiceOutput.allCases {
        XCTAssertFalse(mode.offerForeground(on: output, hasText: true))
        XCTAssertEqual(
          mode.offerForeground(on: output, hasText: false),
          mode == .circle || (mode == .automatic && output == .speaker))
      }
    }
  }
  func testLocalInputAndExplicitQuestions() {
    XCTAssertEqual(QuickCommand.parse("Джарвис, два плюс два"), .reply("4"))
    let router = Router()
    XCTAssertEqual(QuickCommand.parse("Который час", router: router), .reply(router.now.local))
    XCTAssertEqual(QuickCommand.parse("Вопрос зачем нужен компас"), .question("зачем нужен компас"))
    XCTAssertEqual(QuickCommand.parse("расскажи о море"), .reply(QuickCommand.help))
    XCTAssertEqual(QuickCommand.parse("Таймер на 5 минут"), .write(.timer(300)))
    XCTAssertEqual(QuickCommand.parse("Заметка купить хлеб"), .write(.note("купить хлеб")))
  }
  func testSystemCommandDoesNotOpenAppsOrReadProtectedData() {
    for input in [
      "Открой Twitch", "Давай поговорим", "Покажи календарь", "Прочитай память",
      "Прочитай экран", "Сотри всё", "Забудь всё", "Включи фонарик", "Маршрут до парка",
      "Вопрос " + GroqConfig.keyPrefix + UUID().uuidString, "Вопрос первая\nвторая",
    ] {
      guard case .reply(let value) = QuickCommand.parse(input) else {
        return XCTFail("Unexpected dispatch")
      }
      XCTAssertFalse(Router.looksSensitive(value))
    }
  }
}
