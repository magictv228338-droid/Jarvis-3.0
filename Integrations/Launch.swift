import AppIntents
import Foundation
import Observation

// The app and its intents share the same in-process consent, key status, and memory.
@MainActor enum JarvisRuntime {
  static let assistant = Assistant(output: { VoiceRoute.current() })
}

@MainActor @Observable final class Activation {
  static let shared = Activation()
  var queue = LaunchQueue()
}

struct StartJarvis: AppIntent {
  static var title: LocalizedStringResource = "Открыть ассистента"
  static var supportedModes: IntentModes { .foreground(.immediate) }
  @MainActor func perform() async throws -> some IntentResult {
    Activation.shared.queue.request(.open)
    return .result()
  }
}

// No activation request or audio session on the system-only route.
struct AskJarvisInPlace: AppIntent {
  static var title: LocalizedStringResource = "Спросить без открытия"
  static var description = IntentDescription(
    "Принимает текст от Siri или «Команд». Микрофон Jarvis не включается.")
  static let supportedModes: IntentModes = .background
  static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

  @Parameter(title: "Фраза", requestValueDialog: "Что сделать?")
  var phrase: String

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<
    String
  > {
    let answer = try await JarvisRuntime.assistant.systemReply(to: phrase) { message in
      try await requestConfirmation(dialog: "\(message)")
    }
    return .result(value: answer, dialog: "\(answer)")
  }
}

struct ListenJarvis: AppIntent {
  static var title: LocalizedStringResource = "Слушать одну команду в Jarvis"
  static var description = IntentDescription(
    "Выполняет одну команду через iOS. Для режима с кругом запрашивает переход в Jarvis.")
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
  static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

  @Parameter(title: "Фраза")
  var phrase: String?

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let mode = VoiceDisplayMode.saved(in: .standard)
    let selected = VoiceRoute.current()
    if mode.offerForeground(on: selected, hasText: phrase != nil) {
      if systemContext.currentMode == .background {
        guard systemContext.currentMode.canContinueInForeground else {
          return .result(dialog: "Переход недоступен. Используйте «Спросить без открытия».")
        }
        try await continueInForeground(
          "Показать круг и включить микрофон Jarvis?", alwaysConfirm: true)
      }
      try Task.checkCancellation()
      guard
        VoiceDisplayMode.saved(in: .standard).offerForeground(
          on: VoiceRoute.current(), hasText: false)
      else { return .result(dialog: "Выход или режим изменился. Микрофон не включён.") }
      Activation.shared.queue.request(.voice)
      return .result(dialog: "")
    }
    let text: String
    if let phrase { text = phrase } else { text = try await $phrase.requestValue("Что сделать?") }
    guard !selected.headphoneRoute || VoiceRoute.current().headphoneRoute else {
      return .result(dialog: "Наушники отключены. Команда отменена.")
    }
    let answer = try await JarvisRuntime.assistant.systemReply(to: text) { message in
      try await requestConfirmation(dialog: "\(message)")
    }
    return .result(dialog: "\(answer)")
  }
}

struct JarvisShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: AskJarvisInPlace(), phrases: ["Спроси \(.applicationName) без открытия"],
      shortTitle: "Спросить без открытия", systemImageName: "text.bubble")
    AppShortcut(
      intent: ListenJarvis(), phrases: ["Слушай команду в \(.applicationName)"],
      shortTitle: "Слушать команду", systemImageName: "mic.fill")
    AppShortcut(
      intent: StartJarvis(), phrases: ["Открой \(.applicationName)"],
      shortTitle: "Открыть Jarvis", systemImageName: "waveform")
  }
}
