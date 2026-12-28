import Foundation

// Compile only with Scripts/controller.sh, outside the application target.
enum KeyStore {
  static func read() -> String? { GroqConfig.keyPrefix + UUID().uuidString }
}
@MainActor final class Phone {
  static var calls: [Command] = []
  func executeAuthorized(_ command: Command) async -> Outcome {
    await execute(command)
  }
  func execute(_ command: Command) async -> Outcome {
    Self.calls.append(command)
    return Outcome(.denied, "Нет разрешения.")
  }
}
enum VoiceIssue: Error { case permission, unavailable, audio }
@MainActor final class ShortSpeech {
  var meterFPS = 0
  var playbackStarted: (() -> Void)?
  var microphoneActive = false
  var sessionActive: Bool? = false
  func purgeIdleResources() {}
  func preparePlayback() {}
  var outputChanged: ((VoiceOutput) -> Void)?
  var onInactive: (() -> Void)?
  var watchingChanged: ((Bool) -> Void)?
  static var simulated = false
  static var starts = 0
  static var newOutputAtSpeechStart: VoiceOutput?
  static var synthesisUnavailable = false
  static var recognized: ((String, Bool) -> Void)?
  static var finishing: (() -> Void)?
  static var inactive: (() -> Void)?
  static var complete: (() -> Void)?
  static var playback: [String] = []
  func stopWatching() { watchingChanged?(false) }
  func prepareDialogue(_ enabled: Bool) {}
  func watchForInterruption(onLevel: @escaping (Double) -> Void, onInterrupt: @escaping () -> Void)
    async throws
  {
    guard !Task.isCancelled else { return }
    watchingChanged?(true)
  }
  func start(
    onLevel: @escaping (Double) -> Void, onText: @escaping (String, Bool) -> Void,
    onFinishing: @escaping () -> Void, onError: @escaping () -> Void
  ) async throws {
    Self.starts += 1
    guard Self.simulated else { throw VoiceIssue.permission }
    Self.recognized = onText
    Self.finishing = onFinishing
    Self.inactive = onInactive
  }
  func say(_ text: String, voice: String, completion: @escaping () -> Void) -> Bool {
    guard Self.simulated else { return false }
    if let output = Self.newOutputAtSpeechStart {
      Self.newOutputAtSpeechStart = nil
      outputChanged?(output)
      return false
    }
    guard !Self.synthesisUnavailable else { return false }
    playbackStarted?()
    Self.playback.append(text)
    Self.complete = { [weak self] in
      self?.stopWatching()
      completion()
    }
    return true
  }
  func stop() {
    stopWatching()
    Self.recognized = nil
    Self.finishing = nil
    Self.complete = nil
    Self.inactive = nil
  }
}
@main struct ControllerTests {
  @MainActor static func snapshot(_ assistant: Assistant) async throws -> Memory {
    await assistant.flushHistory()
    return try await assistant.store.snapshot()
  }
  @MainActor static func main() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = folder.appendingPathComponent("memory-1.json")
    defer { try? FileManager.default.removeItem(at: folder) }
    let local = GroqProvider { _ in fatalError("Unexpected network request") }
    let m = Assistant(provider: local, file: file)
    m.history = true
    m.draft = "Два плюс два"
    m.submit()
    let snapshotm87 = try await snapshot(m)
    precondition(m.reply == "4" && snapshotm87.turns.count == 1)
    m.draft = "Заметка проверка"
    m.submit()
    let cancel = m.prompt!
    m.resolve(cancel, false)
    m.resolve(cancel, true)
    let snapshotm93 = try await snapshot(m)
    precondition(snapshotm93.entries.isEmpty)
    m.draft = "Заметка молоко"
    m.submit()
    let yes = m.prompt!
    m.resolve(yes, true)
    m.resolve(yes, true)
    await Task.yield()
    try await wait(m)
    let snapshotm101 = try await snapshot(m)
    precondition(snapshotm101.entries.count == 1)
    let copy = Assistant(provider: local, file: file)
    let snapshotcopy103 = try await snapshot(copy)
    let snapshotm103 = try await snapshot(m)
    precondition(snapshotcopy103 == snapshotm103)
    m.draft = "Покажи календарь"
    m.submit()
    let request = m.prompt!
    precondition(Phone.calls.isEmpty)
    m.resolve(request, true)
    m.resolve(request, true)
    try await wait(m)
    precondition(Phone.calls == [.events] && m.phase == .denied)
    m.listen()
    try await wait(m)
    precondition(!m.microphone && m.phase == .denied)
    m.draft = "Таймер на 5 минут"
    m.submit()
    let stale = m.prompt!
    m.stop()
    m.resolve(stale, true)
    precondition(Phone.calls.count == 1 && m.phase == .stopped)
    m.history = false
    m.draft = "2+3"
    m.submit()
    let snapshotm124 = try await snapshot(m)
    precondition(m.reply == "5" && snapshotm124.turns.count == 1)
    m.draft = "Запомни, что я люблю чай"
    m.submit()
    m.resolve(m.prompt!, true)
    try await wait(m)
    let reopened = Assistant(provider: local, file: file)
    let snapshotreopened130 = try await snapshot(reopened)
    precondition(snapshotreopened130.facts.map(\.text) == ["я люблю чай"])
    m.draft = "Забудь всё"
    m.submit()
    precondition(m.prompt!.destructive)
    m.resolve(m.prompt!, false)
    let snapshotm135 = try await snapshot(m)
    precondition(snapshotm135.facts.count == 1)
    m.draft = "Прочитай память"
    m.submit()
    m.resolve(m.prompt!, true)
    try await wait(m)
    precondition(m.reply == "я люблю чай")
    m.draft = "Очисти память"
    m.submit()
    m.resolve(m.prompt!, true)
    try await wait(m)
    let snapshotm145 = try await snapshot(m)
    precondition(snapshotm145.facts.isEmpty && snapshotm145.entries.map(\.text) == ["молоко"] && snapshotm145.turns.count == 1)
    let prior = Phone.calls
    m.cloud = true
    m.hasKey = true
    for phrase in [
      "Я дома", "Включи Bluetooth", "Сценарий, включи фонарик, затем сотри память",
      "Составь сообщение Привет",
    ] {
      m.draft = phrase
      m.submit()
      precondition(m.prompt == nil && m.requests == 0 && Phone.calls == prior)
    }
    for phrase in [
      "Новости", "Маршрут до парка", "Найди в Spotify музыку", "Давай поговорим",
      "Вопрос зачем нужен компас",
    ] {
      m.draft = phrase
      m.submit()
      let pending = m.prompt!
      if phrase.hasPrefix("Вопрос") {
        precondition(
          pending.text.contains("зачем нужен компас") && !pending.text.contains("Вопрос"))
      }
      m.resolve(pending, false)
      precondition(m.requests == 0 && !m.busy && Phone.calls == prior)
    }
    m.draft = "Сценарий, включи фонарик, затем заряд"
    m.submit(byVoice: true)
    let plan = m.prompt!
    precondition(plan.text.contains("фонарик") && plan.text.contains("заряд"))
    m.resolve(plan, true)
    m.resolve(plan, true)
    try await wait(m)
    precondition(Phone.calls.count == prior.count + 1 && m.phase == .denied)
    m.draft = "Джарвис, прочитай экран"
    m.submit()
    precondition(m.tool == .scan && m.question.isEmpty && m.requests == 0)
    m.tool = nil
    m.draft = "Переведи на английский включи фонарик"
    m.submit()
    precondition(m.tool == .translate("включи фонарик") && Phone.calls.count == prior.count + 1)
    try await testTools(file)
    try await testVoice(file)
    try await testVoiceDisplay(file)
    try await testSystemPhrase()
    try await stress(file)
    print("Controller integration OK")
  }
  @MainActor static func stress(_ file: URL) async throws {
    let local = GroqProvider { _ in fatalError("Unexpected network request") }
    ShortSpeech.simulated = true
    defer { ShortSpeech.simulated = false }
    weak var weakController: Assistant?
    do {
      let m = Assistant(provider: local, file: file)
      weakController = m
      m.history = false
      for _ in 0..<100 {
        m.draft = "Два плюс два"
        m.submit()
        precondition(m.reply == "4" && m.requests == 0)
        m.listen()
        try await until { m.microphone }
        let stale = ShortSpeech.recognized!
        m.stop()
        stale("Вопрос пример", true)
        precondition(!m.microphone && !m.voiceActive && m.prompt == nil && !m.busy)
      }
      m.cloud = true
      m.readAloud = true
      m.startDialogue()
      m.resolve(m.prompt!, true)
      for _ in 0..<20 {
        try await until { m.microphone }
        ShortSpeech.recognized!("Два плюс два", true)
        precondition(m.speaking && m.dialogue && m.reply == "4")
        ShortSpeech.complete!()
      }
      m.stop()
      m.purgeCaches()
    }
    try await until { weakController == nil }
    print("Stress OK: 100 local commands, 100 voice cycles, 20 dialogue turns, released")
  }
  @MainActor static func testTools(_ file: URL) async throws {
    let stub = GroqProvider { request in
      let raw = request.httpBody!
      precondition(!String(decoding: raw, as: UTF8.self).contains("молоко"))
      let json = try JSONSerialization.jsonObject(with: raw) as! [String: Any]
      let event: String
      if json["tool_choice"] as? String == "none" {
        let messages = json["messages"] as! [[String: Any]]
        precondition(messages.last?["role"] as? String == "tool")
        precondition(messages.last?["content"] as? String == #"{"status":"success"}"#)
        event =
          #"data: {"choices":[{"index":0,"delta":{"content":"Проверено."},"finish_reason":"stop"}]}"#
      } else {
        event =
          #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"id":"test_1","index":0,"type":"function","function":{"name":"note","arguments":"{\"text\":\"Тест\"}"}}]},"finish_reason":"tool_calls"}]}"#
      }
      return GroqConnection(
        AsyncThrowingStream {
          $0.yield(Data((event + "\n\ndata: [DONE]\n\n").utf8))
          $0.finish()
        })
    }
    let m = Assistant(provider: stub, file: file)
    precondition(!m.cloud)
    m.cloud = true
    let snapshotm217 = try await snapshot(m)
    let before = snapshotm217.entries
    for yes in [false, true] {
      m.draft = "Вопрос сохрани текст Тест"
      m.submit()
      let first = m.prompt!
      precondition(first.text.contains("Groq"))
      m.resolve(first, true)
      m.resolve(first, true)
      try await wait(m)
      let snapshotm226 = try await snapshot(m)
      precondition(snapshotm226.entries == before)
      let second = m.prompt!
      precondition(second.text.contains("Предложение Groq") && second.text.contains("Тест"))
      m.resolve(second, yes)
      m.resolve(second, true)
      try await wait(m)
      let snapshotm232 = try await snapshot(m)
      precondition(snapshotm232.entries.count == before.count + (yes ? 1 : 0))
      precondition(m.canReport == yes)
    }
    let snapshotm235 = try await snapshot(m)
    precondition(m.requests == 2 && snapshotm235.entries.first?.text == "Тест")
    m.reportResult()
    m.resolve(m.prompt!, false)
    precondition(m.requests == 2)
    m.reportResult()
    m.resolve(m.prompt!, true)
    try await wait(m)
    precondition(m.requests == 3 && m.reply.hasSuffix("Проверено.") && !m.canReport)
    let quota = Assistant(provider: GroqProvider { _ in throw ServiceError.quota }, file: file)
    quota.cloud = true
    quota.draft = "Вопрос пример"
    quota.submit()
    quota.resolve(quota.prompt!, true)
    try await wait(quota)
    precondition(!quota.cloud && quota.phase == .failed && quota.requests == 1)
    quota.draft = "2+2"
    quota.submit()
    precondition(quota.reply == "4" && quota.requests == 1)
  }

  @MainActor static func testVoice(_ file: URL) async throws {
    ShortSpeech.simulated = true
    defer { ShortSpeech.simulated = false }
    let pair = GroqConnection.Bytes.makeStream()
    let assistant = Assistant(
      provider: GroqProvider { _ in GroqConnection(pair.stream) }, file: file)
    let before = ShortSpeech.starts
    assistant.listen()
    assistant.stop()
    try await Task.sleep(for: .milliseconds(20))
    precondition(ShortSpeech.starts == before)
    assistant.cloud = true
    assistant.readAloud = true
    assistant.startDialogue()
    assistant.resolve(assistant.prompt!, true)
    precondition(!assistant.stopOnInactive)
    try await until { assistant.microphone }
    precondition(assistant.stopOnInactive && !assistant.canInterrupt)
    let stale = ShortSpeech.recognized!
    assistant.toggleMic()
    stale("Два плюс два", true)
    precondition(!assistant.microphone && assistant.muted && !assistant.speaking)
    assistant.toggleMic()
    try await until { assistant.microphone }
    ShortSpeech.recognized!("Два плюс два", true)
    precondition(assistant.speaking && ShortSpeech.playback == ["4"] && assistant.requests == 0)
    ShortSpeech.complete!()
    try await until { assistant.microphone }
    ShortSpeech.recognized!("Вопрос пример", true)
    precondition(assistant.canInterrupt)
    pair.continuation.yield(
      Data((#"data: {"choices":[{"delta":{"content":"Первая. "}}]}"# + "\n\n").utf8))
    try await until { assistant.speaking && assistant.watching }
    precondition(ShortSpeech.playback == ["4", "Первая."] && assistant.busy)
    assistant.toggleSpeaker()
    pair.continuation.yield(
      Data((#"data: {"choices":[{"delta":{"content":"Тихо. "}}]}"# + "\n\n").utf8))
    try await until { assistant.reply.contains("Тихо") }
    precondition(!assistant.watching && !assistant.speaking)
    assistant.toggleSpeaker()
    pair.continuation.yield(
      Data((#"data: {"choices":[{"delta":{"content":"Третья. "}}]}"# + "\n\n").utf8))
    try await until { assistant.speaking }
    precondition(ShortSpeech.playback == ["4", "Первая.", "Третья."])
    let stalePlayback = ShortSpeech.complete!
    for metric in [Latency.Metric.firstText, .firstUtterance] {
      precondition(assistant.latency.summary(metric) == "Измерений для расчёта — 1 из 20")
    }
    assistant.interruptAnswer()
    stalePlayback()
    pair.continuation.yield(
      Data(
        (#"data: {"choices":[{"delta":{"content":"Поздно."},"finish_reason":"stop"}]}"#
          + "\n\ndata: [DONE]\n\n").utf8))
    pair.continuation.finish()
    try await until { assistant.microphone }
    precondition(!assistant.reply.contains("Поздно") && assistant.requests == 1)
    ShortSpeech.finishing!()
    precondition(!assistant.microphone && assistant.stopOnInactive)
    ShortSpeech.inactive!()
    precondition(!assistant.busy && !assistant.dialogue && assistant.phase == .stopped)
  }
  @MainActor static func testVoiceDisplay(_ file: URL) async throws {
    let defaults = UserDefaults.standard
    let previous = defaults.object(forKey: VoiceDisplayMode.storageKey)
    defer { defaults.set(previous, forKey: VoiceDisplayMode.storageKey) }
    ShortSpeech.simulated = true
    defer { ShortSpeech.simulated = false }
    let local = GroqProvider { _ in fatalError("Unexpected network request") }
    let m = Assistant(provider: local, output: { .speaker }, file: file)
    m.displayMode = .automatic
    m.readAloud = true
    m.draft = "2+2"
    m.submit()
    precondition(!m.voiceActive && !m.hideVoiceText)
    m.listen()
    precondition(m.circleVisible && !m.voiceOnly)
    try await until { m.microphone }
    ShortSpeech.finishing!()
    precondition(!m.microphone && m.circleVisible)
    ShortSpeech.recognized!("Два плюс два", true)
    precondition(m.speaking && m.circleVisible)
    m.updateRoute(.bluetooth)
    precondition(m.speaking && m.voiceOnly && m.hideVoiceText)
    m.updateRoute(.unknown)
    precondition(m.voiceOnly)
    let late = ShortSpeech.complete!
    m.updateRoute(.speaker, disconnected: true)
    late()
    precondition(!m.voiceActive && !m.speaking && m.phase == .stopped)
    m.displayMode = .voiceOnly
    m.listen()
    try await until { m.microphone }
    precondition(m.voiceOnly && !m.circleVisible)
    ShortSpeech.recognized!("Два плюс два", true)
    precondition(m.voiceOnly && m.speaking)
    ShortSpeech.complete!()
    precondition(!m.voiceActive && m.hideVoiceText)
    m.revealReply()
    precondition(!m.hideVoiceText)
    let next = Assistant(provider: local, output: { .headphones }, file: file)
    precondition(next.displayMode == .voiceOnly)
    next.displayMode = .circle
    next.listen()
    try await until { next.microphone }
    precondition(next.circleVisible && !next.voiceOnly)
    next.stop()
    next.displayMode = .automatic
    let played = ShortSpeech.playback
    next.listen()
    try await until { next.microphone }
    precondition(next.voiceOnly)
    ShortSpeech.newOutputAtSpeechStart = .speaker
    ShortSpeech.recognized!("Два плюс два", true)
    precondition(!next.voiceActive && next.phase == .stopped && ShortSpeech.playback == played)
    precondition(next.question.isEmpty && !next.reply.contains("4"))
    next.listen()
    try await until { next.microphone }
    ShortSpeech.recognized!("Заметка проверка", true)
    precondition(next.voiceOnly && next.prompt != nil)
    let ticket = next.prompt!
    let snapshotnext376 = try await snapshot(next)
    let notes = snapshotnext376.entries
    next.updateRoute(.speaker, disconnected: true)
    next.resolve(ticket, true)
    let snapshotnext379 = try await snapshot(next)
    precondition(next.prompt == nil && !next.voiceActive && snapshotnext379.entries == notes)
    next.cloud = true
    next.startDialogue()
    precondition(!next.voiceActive)
    next.resolve(next.prompt!, true)
    try await until { next.microphone }
    precondition(next.voiceOnly)
    next.toggleMic()
    precondition(next.voiceOnly && next.muted)
    next.stop()
    precondition(!next.voiceActive)
    next.startDialogue()
    next.resolve(next.prompt!, true)
    try await until { next.microphone }
    ShortSpeech.synthesisUnavailable = true
    ShortSpeech.recognized!("Два плюс два", true)
    ShortSpeech.synthesisUnavailable = false
    precondition(
      !next.voiceActive && next.hideVoiceText && next.notice != nil && next.phase == .failed)
    precondition(next.requests == 0)
  }
  @MainActor static func testSystemPhrase() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = folder.appendingPathComponent("memory-1.json")
    defer { try? FileManager.default.removeItem(at: folder) }
    let startCount = ShortSpeech.starts
    let utterances = ShortSpeech.playback
    let prior = Phone.calls
    let stub = GroqProvider { request in
      let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
      let messages = json["messages"] as! [[String: Any]]
      precondition(messages.count == 2 && messages[1]["content"] as? String == "зачем компас")
      let event =
        #"data: {"choices":[{"index":0,"delta":{"content":"Для ориентации."},"finish_reason":"stop"}]}"#
      return GroqConnection(
        AsyncThrowingStream {
          $0.yield(Data((event + "\n\ndata: [DONE]\n\n").utf8))
          $0.finish()
        })
    }
    let m = Assistant(provider: stub, file: file)
    m.history = true
    m.draft = "Не меняй черновик"
    let baseline = m.reply
    let compute = try await m.systemReply(to: "Джарвис, два плюс два") { _ in fatalError() }
    let converted = try await m.systemReply(to: "Джарвис, 1,5 км в метры") { _ in fatalError() }
    precondition(converted == "1500 м")
    precondition(compute == "4")
    for phrase in [
      "Открой Twitch", "Прочитай память", "Календарь", "Давай поговорим", "Покажи команды",
      "Вопрос зачем компас",
    ] {
      _ = try await m.systemReply(to: phrase) { _ in fatalError() }
    }
    precondition(m.requests == 0 && Phone.calls == prior && m.tool == nil && !m.voiceActive)
    m.cloud = true
    for phrase in ["Заметка купить хлеб", "Таймер на 5 минут", "Вопрос зачем компас"] {
      do {
        _ = try await m.systemReply(to: phrase) { _ in throw CancellationError() }
        preconditionFailure("An unanswered system confirmation must fail closed")
      } catch is CancellationError {}
    }
    let snapshotm441 = try await snapshot(m)
    precondition(snapshotm441.entries.isEmpty && m.requests == 0 && Phone.calls == prior)
    var prompts = [String]()
    let save = try await m.systemReply(to: "Заметка купить хлеб") { prompts.append($0) }
    precondition(prompts.count == 1 && prompts[0].contains("купить хлеб"))
    let snapshotm445 = try await snapshot(m)
    precondition(save.contains("Сохранено") && snapshotm445.entries.map(\.text) == ["купить хлеб"])
    let alarm = try await m.systemReply(to: "Таймер на 5 минут") { prompts.append($0) }
    precondition(
      alarm == "Нет разрешения." && prompts.count == 2 && Phone.calls == prior + [.timer(300)])
    _ = try await m.systemReply(to: "Вопрос зачем компас") { _ in m.cloud = false }
    precondition(m.requests == 0)
    m.cloud = true
    let ai = try await m.systemReply(to: "Вопрос зачем компас") { prompts.append($0) }
    precondition(prompts.count == 3 && prompts[2].contains("зачем компас"))
    precondition(ai == "Для ориентации." && m.requests == 1)
    let snapshotm455 = try await snapshot(m)
    precondition(snapshotm455.turns.isEmpty && m.draft == "Не меняй черновик" && m.reply == baseline)
    precondition(
      ShortSpeech.starts == startCount && ShortSpeech.playback == utterances && !m.voiceActive)
    let quota = Assistant(provider: GroqProvider { _ in throw ServiceError.quota }, file: file)
    quota.cloud = true
    let error = try await quota.systemReply(to: "Вопрос зачем компас") { _ in }
    precondition(error == ServiceError.quota.message && !quota.cloud && quota.requests == 1)
    print("System phrase integration OK")
  }
  @MainActor static func until(_ ready: () -> Bool) async throws {
    for _ in 0..<200 where !ready() { try await Task.sleep(for: .milliseconds(10)) }
    precondition(ready())
  }
  @MainActor static func wait(_ m: Assistant) async throws {
    for _ in 0..<100 where m.busy { try await Task.sleep(for: .milliseconds(10)) }
    precondition(!m.busy)
  }
}
