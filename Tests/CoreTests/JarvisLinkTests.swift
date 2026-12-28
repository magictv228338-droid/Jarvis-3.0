import XCTest

@testable import JarvisCore

// Indices are 1-based positions of text.match in the supplied workflow.
// The remaining matches (32, 82, 140, 344) examine intermediate values.
final class JarvisLinkTests: XCTestCase {
  func testRepresentativePhrases() throws {
    let r = Router()
    let routes: [(Int, String, Command)] = [
      (
        3, "Сценарий, включи фонарик, затем заряд",
        .device(try XCTUnwrap(DevicePlan([.torch(true), .battery])))
      ),
      (14, "На этом всё", .stop),
      (18, "Тест связи", .voiceTest),
      (25, "Помощь", .tool(.examples)),
      (126, "Включи фонарик", .device(try XCTUnwrap(DevicePlan([.torch(true)])))),
      (132, "Выключи фонарь", .device(try XCTUnwrap(DevicePlan([.torch(false)])))),
      (
        138, "Яркость экрана на 45 процентов", .device(try XCTUnwrap(DevicePlan([.brightness(45)])))
      ),
      (146, "Сколько осталось заряда", .device(try XCTUnwrap(DevicePlan([.battery])))),
      (152, "Доложи обстановку", .device(try XCTUnwrap(DevicePlan([.report])))),
      (164, "Который час", .answer(r.now.local)),
      (180, "Прочитай новости", .news),
      (188, "Открой Spotify", .external(.spotify)),
      (200, "Открой карты", .external(.maps)),
      (206, "Запусти заметки", .showEntries),
      (212, "Открой календарь", .events),
      (218, "Открой ChatGPT", .external(.chatGPT)),
      (224, "Открой Телеграм", .external(.telegram)),
      (230, "Найди в Spotify джаз", .external(.music("джаз"))),
      (262, "Запомни, что я люблю чай", .remember("я люблю чай")),
      (272, "Прочитай память", .recall),
      (284, "Очисти память", .forget),
      (291, "Запиши в заметки, купить хлеб", .note("купить хлеб")),
      (298, "Напомни без срока полить цветы", .undatedReminder("полить цветы")),
      (305, "Составь сообщение скоро буду", .draft("скоро буду")),
      (313, "Маршрут до парка", .external(.route("парка"))),
      (321, "Поищи закат", .external(.search("закат"))),
      (328, "Переведи на английский Добрый день", .tool(.translate("Добрый день"))),
      (336, "Посчитай 2+3*4", .answer("14")),
      (359, "Давай поговорим", .conversation),
      (364, "Что на экране", .tool(.scan)),
      (379, "Вопрос зачем нужен компас", .question("зачем нужен компас")),
    ]
    let manual: [(Int, String)] = [
      (30, "Я дома"), (80, "Я ухожу"), (100, "Включи Wi-Fi"), (106, "Отключи Wi-Fi"),
      (112, "Включи Bluetooth"), (118, "Отключи Bluetooth"), (171, "Погода сегодня"),
      (194, "Открой камеру"), (238, "Продолжи музыку"), (244, "Пауза"),
      (250, "Следующий трек"), (256, "Предыдущая песня"), (354, "Арсенал"),
    ]
    XCTAssertEqual(Set(routes.map { $0.0 } + manual.map { $0.0 }).count, 44)
    for (n, phrase, expected) in routes {
      XCTAssertEqual(r.parse("Джарвис, пожалуйста, " + phrase), expected, "Действие №\(n)")
    }
    for (n, phrase) in manual {
      guard case .unsupported = r.parse(phrase) else {
        return XCTFail("Ожидался ручной путь для №\(n)")
      }
    }
  }
}
