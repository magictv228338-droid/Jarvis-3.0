import Foundation

#if canImport(SwiftUI) || VERIFY_OBSERVATION
  import Observation
#endif

enum Phase: String {
  case waiting = "Ожидание"
  case listening = "Слушаю"
  case thinking = "Думаю"
  case speaking = "Говорю"
  case acting = "Выполняю действие"
  case offline = "Нет сети"
  case denied = "Нет разрешения"
  case failed = "Ошибка"
  case stopped = "Остановлено"
  case review = "Нужно подтверждение"
}

#if canImport(SwiftUI) || VERIFY_OBSERVATION
  @Observable
#endif
@MainActor final class Assistant {
  struct Prompt: Identifiable {
    let id = UUID()
    let text: String
    let destructive: Bool
    let run: (Bool) -> Void
  }
  var prompt: Prompt?
  var notice: String?
  var tool: LocalTool?
  var entriesRequest = UUID()
  var phase = Phase.waiting
  var reply = "Чем помочь?"
  var question = ""
  var draft = ""
  var memory = Memory()
  var microphone = false
  var level = 0.0
  var displayMode = VoiceDisplayMode.saved(in: .standard) {
    didSet { UserDefaults.standard.set(displayMode.rawValue, forKey: VoiceDisplayMode.storageKey) }
  }
  private var routing = VoiceRouting()
  private let currentOutput: @MainActor () -> VoiceOutput
  var output: VoiceOutput { routing.output }
  var voiceActive: Bool {
    dialogue || isCapturing || (spoken && (busy || speaking || (phase == .review && prompt != nil)))
  }
  var circleVisible: Bool { voiceActive && displayMode.usesCircle(on: output) }
  var voiceOnly: Bool { voiceActive && !displayMode.usesCircle(on: output) }
  private(set) var hideVoiceText = false
  func revealReply() { hideVoiceText = false }
  func refreshRoute(disconnected: Bool = false) {
    updateRoute(currentOutput(), disconnected: disconnected)
  }
  func updateRoute(_ next: VoiceOutput, disconnected: Bool = false) {
    let wasActive = voiceActive || preparingSpeech
    let lostOutput = routing.change(to: next, disconnected: disconnected)
    if wasActive && lostOutput {
      stop()
      reply = "Звуковой выход отключён. Разговор остановлен."
      question = ""
      hideVoiceText = false
      return
    }
    if voiceOnly || (preparingSpeech && !displayMode.usesCircle(on: output)) {
      hideVoiceText = true
    }
  }
  var busy = false
  var hasKey = KeyStore.read() != nil
  var requests = 0
  var apiState = "Запросов ещё не было"
  var history = UserDefaults.standard.bool(forKey: "history") {
    didSet { UserDefaults.standard.set(history, forKey: "history") }
  }
  var brief = !UserDefaults.standard.bool(forKey: "detailed") {
    didSet { UserDefaults.standard.set(!brief, forKey: "detailed") }
  }
  var cloud = false
  var audit: [String] = []
  var latency = Latency()
  private var waitingForTextSince: TimeInterval?
  private var waitingForSpeechSince: TimeInterval?
  private var recognizedAt: TimeInterval?
  private var gate = Gate()
  private let phone = Phone()
  private var handlingSystemPhrase = false
  private var work: Task<Void, Never>?
  private var generation = UUID()
  private let provider: any AIProvider
  private var report: ToolReport?
  private var turns: [GroqTurn] = []
  private var voiceQueue = SpeechQueue()
  private var watchingTask: Task<Void, Never>?
  var watching = false
  var canReport: Bool { report != nil && !dialogue && !speaking && !busy && cloud }
  var canInterrupt: Bool { dialogue && !isCapturing && prompt == nil && (receiving || speaking) }
  var stopOnInactive: Bool {
    microphone || speaking || ((dialogue || isCapturing) && !awaitingAccess)
  }
  private var awaitingAccess = false
  private var preparingSpeech = false
  private var isCapturing = false
  private var receiving = false
  private var resuming: Task<Void, Never>?
  private let file: URL
  private var readable = true

  init(
    provider: any AIProvider = GroqProvider(),
    output: @escaping @MainActor () -> VoiceOutput = { .unknown },
    file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("memory-1.json")
  ) {
    self.provider = provider
    self.file = file
    self.currentOutput = output
    short.outputChanged = { [weak self] value in self?.updateRoute(value) }
    refreshRoute()
    short.onInactive = { [weak self] in self?.stop() }
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: file.path) {
        memory = try Memory.decode(Data(contentsOf: file))
      }
    } catch {
      readable = false
      notice = "Память недоступна. Запись заблокирована до повторного запуска."
    }
  }

  @discardableResult func update(_ change: (inout Memory) -> Void) -> Bool {
    guard readable else {
      notice = "Память защищена от перезаписи."
      return false
    }
    var copy = memory
    change(&copy)
    do {
      try copy.write(to: file)
      memory = copy
      return true
    } catch {
      notice = "Запись не удалась. Проверьте объём памяти и размер данных."
      return false
    }
  }
  func ask(_ text: String, erase: Bool = false, run: @escaping (Bool) -> Void) {
    guard prompt == nil else { return }
    prompt = Prompt(text: text, destructive: erase, run: run)
  }
  func resolve(_ p: Prompt, _ yes: Bool) {
    guard prompt?.id == p.id else { return }
    prompt = nil
    p.run(yes)
  }
  private func resetTurn() {
    generation = UUID()
    if receiving { apiState = "Запрос отменён" }
    work?.cancel()
    work = nil
    busy = false
    microphone = false
    level = 0
    phase = .stopped
    short.stop()
    watchingTask?.cancel()
    resuming?.cancel()
    resuming = nil
    watching = false
    isCapturing = false
    awaitingAccess = false
    receiving = false
    voiceQueue = SpeechQueue()
    report = nil
    speaking = false
    spoken = false
    recognizedAt = nil
    waitingForTextSince = nil
    waitingForSpeechSince = nil
  }
  func stop() {
    dialogue = false
    turns.removeAll()
    silent = false
    muted = false
    spoken = false
    if let pending = prompt {
      prompt = nil
      pending.run(false)
    }
    resetTurn()
  }
  func submit(byVoice: Bool = false) {
    guard !busy, prompt == nil, !draft.isEmpty else { return }
    let arrival = ProcessInfo.processInfo.systemUptime
    if dialogue && byVoice { resetTurn() } else { stop() }
    spoken = byVoice
    hideVoiceText = byVoice && !displayMode.usesCircle(on: output)
    if byVoice { recognizedAt = arrival }
    guard !Router.looksSensitive(draft) else {
      draft = ""
      question = ""
      finish("Похоже на секрет. Введите ключ только в настройках.", phase: .failed, save: false)
      return
    }
    question = draft
    draft = ""
    reply = ""
    let cmd = Router().parse(question)
    switch cmd {
    case .tool(let action):
      stop()
      question = ""
      phase = .waiting
      reply = "Чем помочь?"
      tool = action
    case .stop:
      stop()
      reply = "Остановлено."
    case .device(let plan) where !plan.needsReview: execute(cmd)
    case .answer(let t):
      finish(t)
      if let recognizedAt { latency.record(.local, from: recognizedAt) }
    case .clarify(let t): finish(t, save: false)
    case .conversation:
      if dialogue {
        finish("Я слушаю.", save: false)
        return
      }
      guard cloud, hasKey else {
        finish(
          "Для разговора проверьте бесплатный тариф и включите Groq в настройках.", save: false)
        return
      }
      startDialogue()
    case .voiceTest:
      if byVoice {
        finish("Связь есть. Я вас слышу.", save: false)
      } else {
        ask("Включить микрофон для проверки локального распознавания? Скажите «Проверка связи».") {
          [weak self] yes in
          if yes { self?.listen() } else { self?.stop() }
        }
      }
    case .unsupported(let message): finish(message, save: false)
    case .draft(let text):
      stop()
      finish("Черновик • ничего не отправлено\n" + text, save: false)
    case .showEntries:
      entriesRequest = UUID()
      reply = "Записи Jarvis"
    case .question, .unknown:
      let payload: String
      if case .question(let text) = cmd { payload = text } else { payload = question }
      guard cloud, hasKey else {
        finish(
          cmd == .unknown
            ? "Локальная команда не распознана. " + Router.help
            : "Для вопросов включите Groq в настройках.", save: false)
        return
      }
      if dialogue {
        send(.question(payload, context: turns))
        return
      }
      phase = .review
      ask("Отправить в Groq только эту фразу?\n" + payload) { [weak self] yes in
        if yes { self?.send(.question(payload, context: [])) } else { self?.stop() }
      }
    default: propose(cmd)
    }
  }
  func reportResult() {
    guard canReport, let report else { return }
    let text =
      "Передать в Groq исходный запрос, предложенную функцию с аргументами и статус «"
      + report.status.title + "»?\n" + report.prompt + "\n" + report.call.command.summary
    ask(text) { [weak self] yes in
      guard let self, yes, self.canReport else { return }
      self.resetTurn()
      self.send(.report(report))
    }
  }

  private func send(_ input: GroqInput) {
    guard cloud, hasKey, let key = KeyStore.read(), GroqConfig.validKey(key) else {
      serviceFailure(.key)
      return
    }
    phase = .thinking
    busy = true
    receiving = true
    requests += 1
    waitingForTextSince = ProcessInfo.processInfo.systemUptime
    waitingForSpeechSince = spoken && !silent && readAloud ? waitingForTextSince : nil
    apiState = "Получаю ответ Groq…"
    let id = generation
    let prior = reply
    let prefix = prior.isEmpty ? "Groq • " : prior + "\n\nGroq • "
    work = Task {
      do {
        let answer = try await provider.answer(input, key: key, short: brief) { [weak self] text in
          guard let self, self.generation == id, self.receiving else { return }
          if let start = self.waitingForTextSince,
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          {
            self.latency.record(.firstText, from: start)
            self.waitingForTextSince = nil
          }
          self.reply = prefix + text
          self.queueSpeech(text, final: false)
        }
        guard generation == id else { return }
        apiState = "Ответ Groq получен"
        receiving = false
        busy = false
        switch answer {
        case .text(let s):
          if dialogue, case .question(let prompt, _) = input {
            turns = Array((turns + [GroqTurn(question: prompt, answer: s)]).suffix(2))
          }
          if case .report = input {
            finish(prefix + s, save: false, spokenText: s)
          } else {
            finish(prefix + s, save: !dialogue, spokenText: s)
          }
        case .proposal(let call):
          waitingForTextSince = nil
          waitingForSpeechSince = nil
          guard case .question(let prompt, _) = input else { throw ServiceError.malformed }
          propose(call.command, source: (prompt, call))
        }
      } catch {
        if generation == id {
          serviceFailure(error as? ServiceError ?? .offline)
          if !prior.isEmpty { reply = prior + "\n" + reply }
        }
      }
    }
  }
  private func serviceFailure(_ e: ServiceError) {
    stop()
    apiState = e.message
    if [.quota, .key, .denied].contains(e) { cloud = false }
    finish(e.message, phase: e == .offline ? .offline : .failed, save: false)
  }
  private func propose(_ command: Command, source: (String, GroqCall)? = nil) {
    let ticket = Ticket(command, id: generation)
    gate.present(ticket)
    phase = .review
    ask(
      (source != nil ? "Предложение Groq\n" : "") + command.summary + "?", erase: command == .forget
    ) {
      [weak self] yes in
      guard let self else { return }
      guard let c = self.gate.resolve(ticket.id, allow: yes) else {
        self.finish("Отменено.", save: false)
        return
      }
      self.execute(c, source: source)
    }
  }
  private func execute(_ c: Command, source: (String, GroqCall)? = nil) {
    let start = ProcessInfo.processInfo.systemUptime
    phase = .acting
    busy = true
    let id = generation
    work = Task {
      guard generation == id else { return }
      let result: Outcome
      switch c {
      case .news: result = await Headlines.read()
      case .remember(let fact):
        result =
          update { $0.entries.insert(Entry(text: fact, fact: true), at: 0) }
          ? Outcome(.success, "Запомнил на этом устройстве.")
          : Outcome(.error, "Не удалось сохранить факт.")
      case .recall:
        let facts = memory.facts
        let more = facts.count > 8 ? "\nОстальные факты доступны в записях." : ""
        result = Outcome(
          .success,
          facts.isEmpty
            ? "Личная память пуста." : facts.prefix(8).map(\.text).joined(separator: "\n") + more)
      case .forget:
        result =
          update { $0.entries.removeAll { $0.fact == true } }
          ? Outcome(.success, "Личная память очищена. Заметки и задачи сохранены.")
          : Outcome(.error, "Не удалось очистить память.")
      case .note(let text), .todo(let text):
        result =
          update({ $0.entries.insert(Entry(text: text, task: c == .todo(text)), at: 0) })
          ? Outcome(.success, "Сохранено в записях.") : Outcome(.error, "Не удалось сохранить.")
      case .search(let q):
        let found = memory.search(q)
        result = Outcome(
          .success,
          found.isEmpty ? "Совпадений нет." : found.prefix(8).map(\.text).joined(separator: "\n"))
      default: result = await phone.execute(c)
      }
      if generation == id && result.status == .success {
        switch c {
        case .device(let plan) where !plan.needsReview:
          if let recognizedAt { latency.record(.local, from: recognizedAt) }
        case .device, .timer, .cancelTimer, .alarm, .alarms, .note, .todo, .search, .remember,
          .recall, .forget:
          latency.record(.action, from: start)
        default: break
        }
      }
      audit.insert(Date().local + " • " + result.status.title, at: 0)
      audit = Array(audit.prefix(10))
      guard generation == id else { return }
      busy = false
      if let (prompt, call) = source {
        report = ToolReport(prompt: prompt, call: call, status: result.status)
      }
      finish(
        result.message,
        phase: result.status == .success ? .waiting : result.status == .denied ? .denied : .failed,
        save: false)
    }
  }
  private func finish(
    _ message: String, phase: Phase = .waiting, save: Bool = true, spokenText: String? = nil
  ) {
    reply = message
    self.phase = speaking ? .speaking : phase
    if phase != .waiting && hideVoiceText {
      question = ""
      hideVoiceText = false
    }
    if history && save && !dialogue && Router.safe(question, limit: 1500) {
      update { $0.record(question, message) }
    }
    if phase == .waiting {
      queueSpeech(spokenText ?? message, final: true)
    } else if dialogue {
      stop()
      self.phase = phase
    }
  }

  private func queueSpeech(_ text: String, final: Bool) {
    guard spoken, dialogue || readAloud, !silent else {
      if silent { voiceQueue.discard(through: text) }
      if final { resumeDialogue() }
      return
    }
    voiceQueue.append(text, final: final)
    playNext()
  }
  private func playNext() {
    guard !speaking else { return }
    guard let sentence = voiceQueue.take() else {
      phase = receiving ? .thinking : .waiting
      if !receiving { resumeDialogue() }
      return
    }
    let id = generation
    short.prepareDialogue(dialogue)
    preparingSpeech = true
    let playing = short.say(sentence, voice: voice) { [weak self] in
      guard let self, self.generation == id else { return }
      self.speaking = false
      self.watchingTask?.cancel()
      self.playNext()
    }
    preparingSpeech = false
    guard generation == id else { return }
    if playing {
      if let start = waitingForSpeechSince {
        latency.record(.firstUtterance, from: start)
        waitingForSpeechSince = nil
      }
      phase = .speaking
      speaking = true
      watchIfNeeded()
    } else {
      voiceQueue = SpeechQueue()
      if hideVoiceText {
        // A blank, silent dialogue must never re-arm the microphone on a playback failure.
        stop()
        phase = .failed
        notice = "Не удалось озвучить ответ. Разговор остановлен. Проверьте звуковой выход."
        return
      }
      if dialogue { silent = true }
      if !receiving {
        phase = .waiting
        resumeDialogue()
      }
    }
  }
  private func watchIfNeeded() {
    guard dialogue, speaking, !muted, !silent, !watching else { return }
    let id = generation
    short.watchingChanged = { [weak self] value in
      guard let self, self.generation == id else { return }
      self.watching = value
      if !value { self.level = 0 }
    }
    watchingTask?.cancel()
    watchingTask = Task { [weak self] in
      guard let self, self.generation == id, !Task.isCancelled else { return }
      try? await self.short.watchForInterruption(
        onLevel: { [weak self] v in self?.meter(v) },
        onInterrupt: { [weak self] in
          guard self?.generation == id else { return }
          self?.interruptAnswer()
        })
    }
  }
  private let short = ShortSpeech()
  var dialogue = false
  var muted = false
  var silent = false
  var speaking = false
  var voice = UserDefaults.standard.string(forKey: "voice") ?? "" {
    didSet { UserDefaults.standard.set(voice, forKey: "voice") }
  }
  var readAloud = !UserDefaults.standard.bool(forKey: "noSpeech") {
    didSet { UserDefaults.standard.set(!readAloud, forKey: "noSpeech") }
  }
  private var spoken = false
  private var levelTime = Date.distantPast
  private func meter(_ v: Double) {
    let now = Date()
    if now.timeIntervalSince(levelTime) >= 0.06 {
      levelTime = now
      level = v
    }
  }
  func listen() {
    guard !dialogue else { return }
    capture()
  }
  private func capture() {
    guard !busy, !speaking, !microphone, prompt == nil, tool == nil, !muted else { return }
    let started = ProcessInfo.processInfo.systemUptime
    if dialogue { resetTurn() } else { stop() }
    let token = generation
    refreshRoute()
    guard generation == token else { return }
    isCapturing = true
    hideVoiceText = !displayMode.usesCircle(on: output)
    awaitingAccess = true
    phase = .thinking
    busy = true
    if !dialogue {
      question = ""
      reply = "Проверяю доступ к речи…"
    }
    let id = generation
    work = Task {
      do {
        guard generation == id, !Task.isCancelled else { return }
        try await short.start(
          onLevel: { [weak self] value in
            if self?.generation == id { self?.meter(value) }
          },
          onText: { [weak self] text, final in
            guard let self, self.generation == id else { return }
            self.question = Router.looksSensitive(text) ? "" : text
            if final {
              self.busy = false
              self.microphone = false
              if text.isEmpty {
                self.voiceError(VoiceIssue.unavailable)
                return
              }
              self.draft = text
              self.submit(byVoice: true)
            }
          },
          onFinishing: { [weak self] in
            guard let self, self.generation == id else { return }
            self.microphone = false
            self.level = 0
            self.phase = .thinking
          },
          onError: { [weak self] in
            if self?.generation == id { self?.voiceError(VoiceIssue.unavailable) }
          })
        guard generation == id else { return }
        awaitingAccess = false
        microphone = true
        latency.record(.microphone, from: started)
        phase = .listening
        if !dialogue { reply = "" }
      } catch { if generation == id { voiceError(error) } }
    }
  }
  func startDialogue() {
    guard !busy, !dialogue, cloud, hasKey else { return }
    ask(
      "Начать диалог? iPhone распознаёт речь и озвучивает ответы. Для облачных вопросов Groq получает текст и до двух последних пар реплик этого разговора. Микрофон будет включаться для следующих фраз и прерывания озвучки. Завершите кнопкой «Стоп»."
    ) { [weak self] yes in
      guard let self else { return }
      guard yes, self.cloud, self.hasKey else {
        self.reply = "Разговор отменён."
        return
      }
      self.stop()
      self.refreshRoute()
      self.dialogue = true
      self.silent = !self.readAloud
      self.question = ""
      self.reply = "Скажите команду или задайте вопрос."
      self.capture()
    }
  }
  private func resumeDialogue() {
    guard dialogue, !muted, !busy, !speaking, prompt == nil, tool == nil else { return }
    let id = generation
    resuming?.cancel()
    resuming = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(220))
      guard let self, !Task.isCancelled, self.generation == id, self.dialogue, !self.muted else {
        return
      }
      self.capture()
    }
  }
  func interruptAnswer() {
    guard canInterrupt else { return }
    resetTurn()
    phase = .waiting
    resumeDialogue()
  }
  func toggleMic() {
    guard dialogue else { return }
    muted.toggle()
    if muted {
      resuming?.cancel()
      watchingTask?.cancel()
      short.stopWatching()
      if isCapturing {
        resetTurn()
        phase = .waiting
      }
    } else if speaking {
      watchIfNeeded()
    } else {
      resumeDialogue()
    }
  }
  func toggleSpeaker() {
    guard dialogue else { return }
    silent.toggle()
    if silent {
      watchingTask?.cancel()
      waitingForSpeechSince = nil
      voiceQueue.discard()
      if speaking {
        short.stop()
        speaking = false
        phase = receiving ? .thinking : .waiting
        if !receiving { resumeDialogue() }
      }
    }
  }
  private func voiceError(_ error: Error) {
    stop()
    hideVoiceText = false
    question = ""
    if let issue = error as? VoiceIssue {
      phase = .failed
      switch issue {
      case .permission:
        phase = .denied
        reply = "Разрешите микрофон и распознавание в настройках iOS."
      case .unavailable:
        reply =
          "Не удалось распознать речь локально. Проверьте русский язык и введите команду текстом."
      case .audio: reply = "Аудиотракт недоступен. Проверьте микрофон и вывод."
      }
    } else if error is URLError || error is ServiceError {
      serviceFailure(error as? ServiceError ?? .offline)
    } else {
      phase = .failed
      reply = "Голосовой сеанс прерван. Проверьте звук и доступ к сети."
    }
  }
}

// This path deliberately bypasses submit, listen, playback and navigation.
// Siri or Shortcuts owns both the input UI and presentation of the answer.
extension Assistant {
  func systemReply(to phrase: String, confirm: @MainActor (String) async throws -> Void)
    async throws -> String
  {
    try Task.checkCancellation()
    let occupied = "Сначала завершите текущую команду Jarvis."
    guard !handlingSystemPhrase, !busy, !voiceActive, prompt == nil else { return occupied }
    handlingSystemPhrase = true
    defer { handlingSystemPhrase = false }
    let startedOnAccessory = currentOutput().headphoneRoute
    func stillAvailable() throws {
      try Task.checkCancellation()
      guard !busy, !voiceActive, prompt == nil else { throw CancellationError() }
      if startedOnAccessory && !currentOutput().headphoneRoute { throw CancellationError() }
    }

    switch QuickCommand.parse(phrase) {
    case .reply(let answer): return answer
    case .write(let action):
      try await confirm(action.summary + "?")
      try stillAvailable()
      switch action {
      case .note(let text), .todo(let text):
        guard Router.safe(text) else { return "Проверьте текст записи." }
        let saved = update {
          $0.entries.insert(Entry(text: text, task: action == .todo(text)), at: 0)
        }
        return saved ? "Сохранено в записях Jarvis." : "Не удалось сохранить запись."
      case .alarm, .timer, .cancelTimer, .reminder, .undatedReminder, .event:
        return await phone.executeAuthorized(action).message
      default: return QuickCommand.manual
      }
    case .question(let text):
      let offline =
        "Для вопросов разрешите Groq в настройках Jarvis после проверки Free Plan. Сейчас работают локальные команды."
      guard cloud, hasKey else { return offline }
      try await confirm("Передать в Groq только этот вопрос?\n" + text)
      try stillAvailable()
      guard cloud, hasKey, let key = KeyStore.read(), GroqConfig.validKey(key) else {
        return offline
      }
      requests += 1
      do {
        let answer = try await provider.answer(.question(text, context: []), key: key, short: true)
        { _ in }
        try stillAvailable()
        guard cloud else { return offline }
        apiState = "Ответ Groq получен"
        guard case .text(let reply) = answer else {
          return "Действие не выполнялось. Назовите команду напрямую."
        }
        guard !Router.looksSensitive(reply) else { return "Не удалось показать ответ безопасно." }
        return String(reply.prefix(1200))
      } catch is CancellationError { throw CancellationError() } catch {
        let issue = error as? ServiceError ?? .offline
        if [.key, .denied, .quota].contains(issue) { cloud = false }
        apiState = issue.message
        return issue.message
      }
    }
  }
}
