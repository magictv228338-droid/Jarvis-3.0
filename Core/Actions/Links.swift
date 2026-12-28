import Foundation

enum External: Equatable, Sendable {
  case maps, spotify, telegram, chatGPT
  case route(String)
  case search(String)
  case music(String)

  var summary: String {
    switch self {
    case .maps: "Открыть Apple Карты"
    case .spotify: "Открыть open.spotify.com"
    case .telegram: "Открыть web.telegram.org"
    case .chatGPT: "Открыть chatgpt.com"
    case .route(let t): "Передать пункт назначения в Apple Карты «\(t)»"
    case .search(let t): "Передать в поиск Google «\(t)»"
    case .music(let t): "Передать в поиск Spotify «\(t)»"
    }
  }

  private static func encoded(_ t: String) -> String? {
    guard Router.safe(t), !t.contains("://"), t != ".", t != ".." else { return nil }
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    return t.addingPercentEncoding(withAllowedCharacters: allowed)
  }
  var url: URL? {
    switch self {
    case .maps: return URL(string: "https://maps.apple.com/")
    case .spotify: return URL(string: "https://open.spotify.com/")
    case .telegram: return URL(string: "https://web.telegram.org/")
    case .chatGPT: return URL(string: "https://chatgpt.com/")
    case .route(let t):
      return Self.encoded(t).flatMap {
        URL(string: "https://maps.apple.com/directions?destination=" + $0)
      }
    case .search(let t):
      return Self.encoded(t).flatMap { URL(string: "https://www.google.com/search?q=" + $0) }
    case .music(let t):
      return Self.encoded(t).flatMap { URL(string: "https://open.spotify.com/search/" + $0) }
    }
  }
}

extension Router {
  static func bridge(_ line: String, lower s: String) -> Command? {
    if let m = line.prefixMatch(
      of:
        /^(найди в (?:spotify|спотифай|интернете)|поищи|поиск в интернете|загугли|маршрут(?: до)?|проложи маршрут(?: до)?|как добраться до|(?:подготовь |составь |напиши )?сообщение|вопрос|спроси(?: у)?(?: chat ?gpt)?)\b[,:—\s]*/
        .ignoresCase())
    {
      let value = String(line[m.range.upperBound...]).trimmingCharacters(in: .whitespaces)
      let phrase = m.1.lowercased()
      if phrase.hasPrefix("вопрос") || phrase.hasPrefix("спроси") {
        guard safe(value, limit: 1500) else { return .clarify("Добавьте текст вопроса.") }
        return .question(value)
      }
      guard safe(value) else { return .clarify("Уточните текст до 200 знаков.") }
      if phrase.hasSuffix("сообщение") { return .draft(value) }
      let link: External
      if phrase.contains("маршрут") || phrase.hasPrefix("как добраться") {
        link = .route(value)
      } else if phrase.hasSuffix("spotify") || phrase.hasSuffix("спотифай") {
        link = .music(value)
      } else {
        link = .search(value)
      }
      guard link.url != nil else { return .clarify("Введите текст без ссылок.") }
      return .external(link)
    }
    if s.wholeMatch(
      of: /(?:(?:расскажи|прочитай|скажи) )?(?:(?:главные|последние|свежие) )?новости/) != nil
    {
      return .news
    }
    let name = s.replacing(/^(?:открой|запусти)[ ]/, with: "")
    if name != s {
      switch name {
      case "карты": return .external(.maps)
      case "спотифай", "spotify", "спотифай плейер": return .external(.spotify)
      case "telegram", "телеграм", "телеграмм": return .external(.telegram)
      case "чат джи пи ти", "chatgpt", "chat gpt": return .external(.chatGPT)
      case "заметки", "записи": return .showEntries
      case "календарь": return .events
      case "камеру":
        return .unsupported("Откройте камеру с экрана блокировки или через Пункт управления.")
      default: break
      }
    }
    if s.wholeMatch(
      of:
        /(?:я (?:уже )?дома|я (?:приш[её]л|вернулся) домой|домашний режим|я (?:ухожу|выхожу)(?: из дома)?|уходим|ухожу из дома|выход из дома)/
    ) != nil
      || s.wholeMatch(
        of:
          /(?:активируй|включи|включить|отключи|выключи|выключить) (?:вай[ -]?фай|wi[ -]?fi|блю[ -]?ту[зс]|bluetooth|впн|ви пи эн|vpn|х[аэ]пп?|happ)(?: (?:х[аэ]пп?|happ))?/
      ) != nil
    {
      return .unsupported(
        "Сетевые настройки не изменены. Используйте Пункт управления, приложение VPN или исходный JarvisLink."
      )
    }
    switch name {
    case "арсенал", "секретное меню":
      return .unsupported("Это отдельная команда. Откройте её в «Командах».")
    case "следующий трек", "следующая песня", "предыдущий трек", "предыдущая песня", "пауза",
      "останови музыку", "поставь на паузу", "включи музыку", "продолжи музыку",
      "продолжи воспроизведение":
      return .unsupported(
        "Управление чужим проигрывателем недоступно. Используйте Пункт управления.")
    default: break
    }
    if s.wholeMatch(
      of:
        /(?:(?:что за |какая |скажи |расскажи )?погода(?: сейчас| на улице| сегодня)?|прогноз погоды)/
    ) != nil {
      return .unsupported("Погода не подключена. Откройте «Погоду» на iPhone.")
    }
    return nil
  }
}
