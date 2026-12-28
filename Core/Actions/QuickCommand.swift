import Foundation

// A system-provided phrase is data. This route cannot launch an app, arm audio,
// read private stores or execute a command parsed from a model's text.
enum QuickCommand: Equatable, Sendable {
  case reply(String)
  case write(Command)
  case question(String)

  static let help =
    "Например, «Два плюс два», «Который час», «Заметка купить хлеб» или «Вопрос зачем нужен компас»."
  static let manual = "Для этого действия нужен экран Jarvis. Откройте его вручную."

  static func parse(_ raw: String, router: Router = Router()) -> Self {
    guard Router.safe(raw, limit: 1500) else {
      return .reply("Проверьте фразу. Не передавайте ключи или другие секреты.")
    }
    let command = router.parse(raw)
    switch command {
    case .answer(let value): return .reply(value == Router.help ? help : value)
    case .clarify(let value), .unsupported(let value): return .reply(value)
    case .tool(.examples): return .reply(help)
    case .stop: return .reply("Отменено.")
    case .voiceTest: return .reply("Фраза получена. Микрофон Jarvis не включался.")
    case .question(let prompt) where Router.safe(prompt, limit: 1500): return .question(prompt)
    case .timer, .cancelTimer, .alarm, .event, .reminder, .undatedReminder, .note, .todo:
      return .write(command)
    case .unknown: return .reply(help)
    default: return .reply(manual)
    }
  }
}

extension VoiceDisplayMode {
  // For an external trigger, prefer staying in the invoking app when the
  // destination is uncertain, even during transitions between audio routes.
  func offerForeground(on output: VoiceOutput, hasText: Bool) -> Bool {
    guard !hasText, self != .voiceOnly else { return false }
    if self == .circle { return true }
    return output == .speaker
  }
}
