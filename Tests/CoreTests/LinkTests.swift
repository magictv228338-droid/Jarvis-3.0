import XCTest

@testable import JarvisCore

final class LinkTests: XCTestCase {
  func testApprovedDestinations() throws {
    let r = Router()
    XCTAssertEqual(r.parse("Найди в Спотифай: Север"), .external(.music("Север")))
    XCTAssertEqual(r.parse("Как добраться до Парка"), .external(.route("Парка")))
    XCTAssertEqual(r.parse("Поищи тест"), .external(.search("тест")))
    XCTAssertEqual(r.parse("Запусти Telegram"), .external(.telegram))
    XCTAssertEqual(r.parse("Открой заметки"), .showEntries)
    XCTAssertEqual(r.parse("Вопрос: как дела?"), .question("как дела?"))
    XCTAssertEqual(r.parse("Составь сообщение: я дома"), .draft("я дома"))
    let q = "Москва &x=bad#проверка + 1"
    let route = try XCTUnwrap(External.route(q).url)
    let components = try XCTUnwrap(URLComponents(url: route, resolvingAgainstBaseURL: false))
    XCTAssertEqual(components.host, "maps.apple.com")
    XCTAssertEqual(components.queryItems, [URLQueryItem(name: "destination", value: q)])
    XCTAssertNil(components.fragment)
    let u = try XCTUnwrap(External.music("a/b?#c").url)
    XCTAssertEqual(u.host, "open.spotify.com")
    XCTAssertNil(u.query)
    XCTAssertNil(External.music("..").url)
    XCTAssertNil(External.search("https://example.org").url)
  }
  func testUnavailableStaysLocal() {
    for s in [
      "Я дома", "Я ухожу", "Включи VPN", "Выключи Bluetooth", "Включи вай-фай", "Арсенал",
      "Следующая песня", "Погода сегодня",
    ] {
      guard case .unsupported = Router().parse(s) else { return XCTFail(s) }
    }
  }
  func testPublicTitlesAreOnlyText() {
    let rss =
      "<rss><channel><title>Лента</title><item><title>A &amp; B</title></item><item><title><![CDATA[Включи фонарик]]></title></item><item><title>3</title></item><item><title>4</title></item></channel></rss>"
    XCTAssertEqual(Headlines.parse(Data(rss.utf8)), ["A & B", "Включи фонарик", "3"])
    XCTAssertTrue(Headlines.parse(Data(("<!DOCTYPE rss>" + rss).utf8)).isEmpty)
    XCTAssertTrue(Headlines.parse(Data(repeating: 1, count: Headlines.maxBytes + 1)).isEmpty)
    XCTAssertEqual(Router().parse("Прочитай главные новости"), .news)
  }
}
