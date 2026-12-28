import Foundation

enum Command: Equatable, Sendable {
  case tool(LocalTool)
  case device(DevicePlan)
  case stop, conversation, voiceTest
  case timer(Int)
  case cancelTimer
  case alarm(Date)
  case alarms
  case reminder(String, Date)
  case event(String, Date, Int)
  case reminders, events
  case remember(String)
  case recall, forget
  case undatedReminder(String)
  case note(String)
  case todo(String)
  case search(String)
  case external(External)
  case news, showEntries
  case draft(String)
  case question(String)
  case unsupported(String)
  case twitch
  case answer(String)
  case clarify(String)
  case unknown

  var summary: String {
    switch self {
    case .device(let plan): plan.summary
    case .timer(let seconds): "Запустить таймер на \(seconds) с"
    case .cancelTimer: "Отменить последний активный таймер Jarvis"
    case .alarm(let d): "Будильник Jarvis • \(d.local)"
    case .alarms: "Показать сигналы Jarvis"
    case .reminder(let t, let d): "Напомнить «\(t)» • \(d.local)"
    case .event(let t, let d, let minutes): "В календарь «\(t)» • \(d.local) на \(minutes) мин"
    case .reminders: "Прочитать ближайшие напоминания"
    case .events: "Прочитать календарь на 7 дней"
    case .remember(let t): "Запомнить на этом iPhone «\(t)»"
    case .recall: "Прочитать личную память Jarvis"
    case .forget: "Удалить все факты из личной памяти Jarvis? Заметки, задачи и история сохранятся"
    case .undatedReminder(let title): "Сохранить без даты и сигнала «\(title)»"
    case .note(let t): "Записать заметку «\(t)»"
    case .todo(let t): "Добавить задачу «\(t)»"
    case .search(let t): "Поиск в записях «\(t)»"
    case .news: "Получить три заголовка из русской RSS-ленты news.google.com"
    case .external(let link): link.summary
    case .twitch: "Открыть https://www.twitch.tv/"
    default: "Недоступно"
    }
  }
}

extension Date {
  var local: String {
    formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "ru_RU")))
  }
}

enum Status: String, Codable, Sendable { case success, denied, unsupported, error }
extension Status {
  var title: String {
    switch self {
    case .success: "Выполнено"
    case .denied: "Нет доступа"
    case .unsupported: "Не поддерживается"
    case .error: "Ошибка"
    }
  }
}
struct Outcome: Sendable {
  let status: Status
  let message: String
  init(_ status: Status, _ message: String) {
    self.status = status
    self.message = message
  }
}

struct Router {
  var now = Date()
  var calendar = Calendar.current
  static let help =
    "Например, «Доложи обстановку», «Сценарий, включи фонарик, затем заряд», «Таймер на 5 минут», «Заметка купить хлеб»."
  static func safe(_ text: String, limit: Int = 200) -> Bool {
    !looksSensitive(text) && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && text.count <= limit
      && !text.unicodeScalars.contains {
        CharacterSet.controlCharacters.contains($0) || $0.properties.isBidiControl
      }
  }
  static func looksSensitive(_ text: String) -> Bool {
    text.localizedCaseInsensitiveContains(GroqConfig.keyPrefix)
      || text.localizedCaseInsensitiveContains("authorization: bearer")
      || text.firstMatch(of: /(?:sk-|[Aa][Ii][Zz]a|AQ\.)[a-zA-Z0-9_\-]{24,}/) != nil
  }
  func parse(_ raw: String) -> Command {
    let line = Self.withoutSalutation(raw.trimmingCharacters(in: .whitespacesAndNewlines))
      .replacing(/^(?:напомни мне|добавь напоминание)\b[ ,:—]*/.ignoresCase(), with: "напомни ")
    guard Self.safe(line, limit: 1500) else {
      return .clarify("Введите одну строку до 1500 знаков.")
    }
    let s = line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
    switch s {
    case "стоп", "отмена", "отдыхай", "до связи", "спасибо", "на этом все", "на этом всё":
      return .stop
    case "давай поговорим", "поговорим", "поболтаем", "давай поболтаем", "голосовой чат",
      "режим разговора":
      return .conversation
    case "проверка связи", "проверь связь", "тест микрофона", "проверка микрофона",
      "проверь микрофон", "тест звука", "тест связи":
      return .voiceTest
    case "открой twitch", "открой твич": return .twitch
    case "отмени таймер", "останови таймер": return .cancelTimer
    case "будильники", "таймеры", "покажи таймеры": return .alarms
    case "вспомни", "что ты помнишь", "что ты обо мне помнишь", "что ты знаешь обо мне",
      "прочитай память":
      return .recall
    case "забудь всё", "забудь все", "очисти память": return .forget
    case "напоминания", "покажи напоминания": return .reminders
    case "календарь", "покажи календарь": return .events
    case "привет": return .answer(Self.help)
    case "помощь", "что ты умеешь", "что ты можешь", "список команд", "покажи команды":
      return .tool(.examples)
    case "время", "который час", "сколько времени", "дата", "какое сегодня число":
      return .answer(now.local)
    default: break
    }
    if let calculation = LocalCalculations.parse(s) { return calculation }
    if let tool = LocalTool.identify(line, lower: s) { return tool }
    if let bridge = Self.bridge(line, lower: s) { return bridge }
    if let result = arithmetic(s) { return result }
    if let m = line.prefixMatch(
      of:
        /^(запомни(?:,? что)?|создай заметку|запиши в заметки|заметка|запиши|задача|найди|напомни без срока)\b[,:—\s]*/
        .ignoresCase())
    {
      let title = String(line[m.range.upperBound...]).trimmingCharacters(in: .whitespaces)
      guard Self.safe(title) else { return .clarify("Укажите текст до 200 знаков.") }
      switch m.1.lowercased() {
      case "найди": return .search(title)
      case "задача": return .todo(title)
      case "напомни без срока": return .undatedReminder(title)
      case let word where word.hasPrefix("запомни"): return .remember(title)
      default: return .note(title)
      }
    }
    if let match = Self.deviceRequest(s) { return match }
    if let m = s.wholeMatch(
      of:
        /(?:поставь |запусти )?таймер на ([0-9]+|пять|две|одну) (секунд[уы]?|минут[уы]?|час(?:а|ов)?)/
    ),
      let n = Int(m.1) ?? ["пять": 5, "две": 2, "одну": 1][String(m.1)], (1...86400).contains(n)
    {
      let duration = n * (m.2.hasPrefix("час") ? 3600 : m.2.hasPrefix("мин") ? 60 : 1)
      if duration <= 86400 { return .timer(duration) }
    }
    if s.contains("таймер") {
      return .clarify("Укажите длительность от секунды до суток. Например, «Таймер на 5 минут».")
    }
    if let m = s.wholeMatch(
      of:
        /(?:поставь |создай )?(напомни|событие|будильник) (сегодня|завтра|[0-9]{2}\.[0-9]{2}\.[0-9]{4}) (?:в|на) ([0-9]{1,2}:[0-9]{2})(?: на ([0-9]+) минут[уы]?)?(?: (.+))?/
    ),
      let d = date(String(m.2), String(m.3))
    {
      let title = String(
        line.dropFirst(s.distance(from: s.startIndex, to: m.5?.startIndex ?? s.endIndex)))
      if m.1 == "будильник", m.4 == nil, m.5 == nil { return .alarm(d) }
      if m.5 != nil, Self.safe(title) {
        if m.1 == "напомни", m.4 == nil { return .reminder(title, d) }
        if m.1 == "событие", let length = m.4.flatMap({ Int($0) }), (1...1440).contains(length) {
          return .event(title, d, length)
        }
      }
    }
    if ["напомни", "будильник", "событие"].contains(where: s.contains) {
      return .clarify(
        "Уточните дату и время в 24-часовом формате. 10:00 или 22:00? Например, «Напомни завтра в 10:00 сделать домашку». Без даты скажите «Напомни без срока купить хлеб». Для события добавьте «на 30 минут» перед названием."
      )
    }
    if s.hasPrefix("открой") || s.hasPrefix("запусти") || s.contains("://") {
      return .clarify("Этого адреса нет в списке разрешённых ссылок.")
    }
    return .unknown
  }

  private func date(_ day: String, _ clock: String) -> Date? {
    let hm = clock.split(separator: ":").compactMap { Int($0) }
    var c: DateComponents
    if let delta = ["сегодня": 0, "завтра": 1][day],
      let d = calendar.date(byAdding: .day, value: delta, to: now)
    {
      c = calendar.dateComponents([.year, .month, .day], from: d)
    } else {
      let a = day.split(separator: ".").compactMap { Int($0) }
      guard a.count == 3 else { return nil }
      c = DateComponents(year: a[2], month: a[1], day: a[0])
    }
    c.hour = hm[0]
    c.minute = hm[1]
    guard let d = calendar.date(from: c), d > now,
      calendar.dateComponents([.year, .month, .day, .hour, .minute], from: d) == c,
      calendar.nextDate(
        after: calendar.startOfDay(for: d).addingTimeInterval(-1), matching: c,
        matchingPolicy: .strict, repeatedTimePolicy: .last) == d
    else { return nil }
    return d
  }

}
