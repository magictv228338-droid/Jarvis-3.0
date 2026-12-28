import Foundation

enum LocalTool: Identifiable, Equatable, Sendable {
  case examples, scan
  case translate(String)
  var id: String {
    switch self {
    case .examples: "examples"
    case .scan: "scan"
    case .translate: "translate"
    }
  }
  static let catalog: [(String, [String])] = [
    (
      "Телефон",
      [
        "Доложи обстановку", "Сценарий, включи фонарик, затем заряд", "Выключи фонарик",
        "Яркость на 60 процентов", "Проверка связи",
      ]
    ),
    (
      "Время и дела",
      [
        "Поставь таймер на 5 минут", "Таймеры", "Отмени таймер", "Будильник завтра в 07:30",
        "Напомни завтра в 10:00 сделать домашку", "Событие завтра в 14:30 на 45 минут Встреча",
        "Календарь", "Напоминания",
      ]
    ),
    (
      "Мои записи",
      [
        "Запомни, что я люблю чай", "Вспомни", "Забудь всё", "Заметка купить хлеб",
        "Задача проверить расписание", "Найди хлеб",
      ]
    ),
    (
      "Инструменты",
      [
        "Скидка 15% от 1 200 рублей", "Переведи 1,5 километра в метры",
        "Вычисли (два плюс три) умножить на 4", "Прочитай экран",
        "Переведи на английский Добрый день", "Составь сообщение скоро буду",
      ]
    ),
    (
      "Сеть с подтверждением",
      [
        "Прочитай новости", "Маршрут до Красной площади", "Найди в Spotify джаз", "Открой Twitch",
        "Вопрос почему небо голубое", "Давай поговорим",
      ]
    ),
  ]
  static func identify(_ line: String, lower s: String) -> Command? {
    if [
      "что на экране", "прочитай экран", "проанализируй экран", "объясни экран", "прочитай снимок",
    ].contains(s) {
      return .tool(.scan)
    }
    if let m = line.prefixMatch(of: /^переведи(?: на английский)?\b[,:—\s]*/.ignoresCase()) {
      let text = String(line[m.range.upperBound...]).trimmingCharacters(in: .whitespaces)
      guard Router.safe(text, limit: 1000), !text.lowercased().hasPrefix("на ") else {
        return .clarify("Скажите «Переведи на английский» и добавьте текст до 1000 знаков.")
      }
      return .tool(.translate(text))
    }
    return nil
  }
}
