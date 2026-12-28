import XCTest

@testable import JarvisCore

final class ToolTests: XCTestCase {
  func testToolsStayLocal() {
    let r = Router()
    XCTAssertEqual(
      r.parse("Переведи на английский, Добрый вечер!"), .tool(.translate("Добрый вечер!")))
    XCTAssertEqual(r.parse("Джарвис, прочитай экран"), .tool(.scan))
    XCTAssertEqual(r.parse("Что на экране?"), .tool(.scan))
    XCTAssertEqual(r.parse("Покажи команды"), .tool(.examples))
    XCTAssertEqual(r.parse("Переведи выключи фонарь"), .tool(.translate("выключи фонарь")))
  }
  func testCatalog() {
    let r = Router()
    for (_, phrases) in LocalTool.catalog {
      for phrase in phrases {
        switch r.parse(phrase) {
        case .unknown, .clarify, .unsupported: XCTFail(phrase)
        default: break
        }
      }
    }
  }
}
