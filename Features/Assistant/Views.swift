import AVFoundation
import AlarmKit
import EventKit
import Speech
import SwiftUI
import UniformTypeIdentifiers

struct AssistantView: View {
  @Bindable var model: Assistant
  @FocusState private var editing: Bool
  var body: some View {
    VStack {
      ScrollView {
        VStack(spacing: 18) {
          Text("JARVIS  /  4.0").font(.caption.monospaced()).tracking(4).foregroundStyle(.cyan)
          if !editing && !model.busy && !model.voiceActive {
            Button {
              editing = false
              model.listen()
            } label: {
              Image(systemName: "mic.fill").font(.system(size: 36, weight: .medium))
                .foregroundStyle(.cyan)
                .frame(width: 108, height: 108)
                .background(Color.cyan.opacity(0.08), in: Circle())
            }.accessibilityLabel("Слушать одну команду")
              .accessibilityIdentifier("quickMic")
          }
          if model.voiceOnly {
            VoiceSessionStatus(model: model)
          } else {
            Text(model.phase.rawValue).font(.title2.bold())
          }
          if model.voiceOnly || model.hideVoiceText {
            if !model.voiceActive && !model.reply.isEmpty {
              Button("Показать ответ") { model.revealReply() }.accessibilityIdentifier(
                "revealReply")
            }
          } else {
            if !model.question.isEmpty { Text(model.question).foregroundStyle(.secondary) }
            Text(model.reply).font(.title3).textSelection(.enabled).accessibilityIdentifier("reply")
          }
          if model.canReport && !model.busy && model.cloud {
            Button("Объяснить результат в Groq") { model.reportResult() }
              .accessibilityIdentifier("groqReport")
          }
          if !model.voiceActive && !model.busy && !editing && model.draft.isEmpty {
            Button {
              model.tool = .examples
            } label: {
              Label("Список команд", systemImage: "list.bullet")
            }.accessibilityIdentifier("examples")
          }
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).padding()
      }
      .scrollDismissesKeyboard(.interactively)
      if model.voiceOnly {
        VoiceSessionControls(model: model)
      } else {
        ViewThatFits(in: .horizontal) {
          HStack { controls }
          VStack { controls }
        }.buttonStyle(.bordered).padding(.horizontal)
      }
      if !model.busy && !model.voiceActive {
        HStack {
          TextField("Команда", text: $model.draft, axis: .vertical).focused($editing)
            .disabled(model.busy).lineLimit(1...4).textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("command")
            .onSubmit { send() }
          Button(action: send) {
            Image(systemName: "arrow.up.circle.fill").font(.largeTitle).frame(
              minWidth: 44, minHeight: 44)
          }
          .accessibilityLabel("Отправить").accessibilityIdentifier("send")
          .disabled(model.busy || model.microphone || model.draft.isEmpty)
        }.padding()
      }
    }.background(
      LinearGradient(
        colors: [Color(red: 0.03, green: 0.09, blue: 0.16), Color(white: 0.04)], startPoint: .top,
        endPoint: .bottom
      ).ignoresSafeArea()
    )
    .onChange(of: model.voiceActive, initial: true) { _, active in
      if active { editing = false }
    }
    .sheet(item: $model.tool) { tool in
      LocalToolView(tool: tool) { line in model.draft = line }
    }
  }
  @ViewBuilder private var controls: some View {
    if !model.busy && !model.voiceActive {
      Button {
        editing = false
        model.listen()
      } label: {
        Label("Команда", systemImage: "mic.fill")
      }
      if model.cloud && model.hasKey {
        Button("Диалог") {
          editing = false
          model.startDialogue()
        }.accessibilityIdentifier("dialogue")
      }
    }
    Button(role: .destructive) {
      model.stop()
    } label: {
      Label("Стоп", systemImage: "stop.fill")
    }
    .disabled(!model.busy && !model.speaking && !model.voiceActive)
  }
  func send() {
    editing = false
    model.submit()
  }
}

struct EntriesView: View {
  @Bindable var model: Assistant
  @State private var query = ""
  @State private var text = ""
  @State private var task = false
  @State private var editing: Entry?
  @State private var rows: [Entry] = []
  var body: some View {
    NavigationStack {
      List {
        Section(editing == nil ? "Новая запись" : "Изменение") {
          TextField("Текст", text: $text, axis: .vertical)
          Toggle("Задача", isOn: $task)
          Button("Сохранить") {
            model.ask("Сохранить «\(text)»?") { yes in
              guard yes else { return }
              var row = editing ?? Entry(text: text)
              row.text = text
              row.task = task
              if task { row.fact = nil } else { row.done = false }
              let mutation: MemoryEdit = editing == nil ? .upsert(row) : .edit(row)
              Task { if await model.update(mutation) { reset() } }
            }
          }.disabled(!Router.safe(text))
          if editing != nil { Button("Отменить правку") { reset() } }
        }
        ForEach(rows) { row in
          VStack(alignment: .leading, spacing: 8) {
            if row.fact == true {
              Label("Личная память", systemImage: "brain.head.profile").font(.caption)
                .foregroundStyle(.cyan)
            }
            Text(row.text).strikethrough(row.done)
            if row.task {
              Button(row.done ? "Вернуть в работу" : "Завершить") {
                model.ask("Изменить статус «\(row.text)»?") { yes in
                  if yes {
                    Task { await model.update(.toggleTask(row.id)) }
                  }
                }
              }
            }
            Button("Изменить") {
              editing = row
              text = row.text
              task = row.task
            }
            Button("Удалить", role: .destructive) {
              model.ask("Удалить «\(row.text)»?", erase: true) { yes in
                if yes {
                  Task { await model.update(.removeEntry(row.id)) }
                  if editing?.id == row.id { reset() }
                }
              }
            }
          }.buttonStyle(.borderless)
        }
      }.navigationTitle("Записи").searchable(text: $query, prompt: "Найти запись")
      .task(id: "\(model.revision):\(query)") {
        do {
          if !query.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
          let result = try await model.store.entries(query)
          try Task.checkCancellation()
          rows = result
        } catch { if !Task.isCancelled { model.notice = "Записи недоступны." } }
      }
      .onDisappear { rows = []; reset() }
    }
  }
  func reset() {
    text = ""
    editing = nil
    task = false
  }
}

struct HistoryView: View {
  @State private var rows: [Turn] = []
  @State private var more = false

  private func page(_ start: Int) async {
    do {
      await model.flushHistory()
      let chunk = try await model.store.history(offset: start, limit: 20)
      try Task.checkCancellation()
      guard start == rows.count else { return }
      rows.append(contentsOf: chunk)
      more = chunk.count == 20
    } catch { if !Task.isCancelled { model.notice = "История недоступна." } }
  }
  @Bindable var model: Assistant
  var body: some View {
    NavigationStack {
      List {
        Toggle("Сохранять диалоги", isOn: $model.history)
        Text("Здесь сохраняются текстовые реплики. Записей аудио нет.").font(.footnote)
        ForEach(rows) { t in
          VStack(alignment: .leading, spacing: 8) {
            Text(t.created.local).font(.caption)
            Text(t.question).bold()
            Text(t.reply)
            Button("Удалить диалог", role: .destructive) {
              model.ask("Удалить выбранный диалог?", erase: true) { yes in
                if yes { Task { await model.update(.removeTurn(t.id)) } }
              }
            }
          }
        }
        if more {
          ProgressView().id(rows.count).task { await page(rows.count) }
        }
        Button("Очистить историю", role: .destructive) {
          model.ask("Удалить всю историю?", erase: true) { yes in
            if yes { Task { await model.update(.clearHistory) } }
          }
        }
      }.navigationTitle("История")
      .task(id: model.revision) {
        rows = []
        more = false
        await page(0)
      }
      .onDisappear { rows = []; more = false }
    }
  }
}

struct Backup: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  var bytes: Data
  init(_ data: Data) { bytes = data }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw Memory.Failure.invalid }
    bytes = try Memory.decode(data).encode()
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: bytes)
  }
}

struct SettingsView: View {
  @Bindable var model: Assistant
  @Environment(\.scenePhase) private var phase
  @State private var key = ""
  @State private var previewingCircle = false
  @State private var exporting = false
  @State private var importing = false
  @State private var backup: Backup?
  var body: some View {
    NavigationStack {
      Form {
        VoiceDisplaySettings(model: model) { previewingCircle = true }
        Section("Производительность") {
          NavigationLink {
            PerformanceView(model: model)
          } label: {
            Label("Производительность и диагностика", systemImage: "gauge.with.dots.needle.67percent")
          }.accessibilityIdentifier("performanceSettings")
          LabeledContent("Сейчас", value: model.performance.mode.title)
        }
        groqSettings
        Section("Речь на устройстве") {
          Toggle("Озвучивать голосовые ответы", isOn: $model.readAloud)
          NavigationLink("Голос") { VoiceSelection(model: model) }
          Text(
            "В самом Jarvis распознавание и озвучка выполняются на iPhone. Если локальное распознавание недоступно, введите текст. В режиме «Диалог» Groq получает текст облачных вопросов."
          ).font(.footnote)
        }
        Section("Локальные данные") {
          Button("Экспорт JSON") {
            model.ask("Экспортировать записи и историю без шифрования? Выберите защищённое место.")
            { yes in
              if yes {
                Task {
                  await model.flushHistory()
                  do {
                    backup = Backup(try await model.store.export())
                    exporting = true
                  } catch { model.notice = "Ошибка экспорта." }
                }
              }
            }
          }
          Button("Импорт JSON") { importing = true }
          Button("Восстановить копию 3.0") {
            model.ask("Восстановить локальную копию до первой правки? Отличающиеся доступные данные защищены от замены.", erase: true) { yes in
              if yes { Task { await model.restoreBackup() } }
            }
          }
          Button("Стереть историю и записи", role: .destructive) {
            model.ask("Удалить историю и все записи без восстановления?", erase: true) { yes in
              if yes {
                Task {
                  if await model.update(.clear) {
                    model.question = ""
                    model.reply = ""
                  }
                }
              }
            }
          }
        }
        Section("Диагностика") {
          Text("iOS " + UIDevice.current.systemVersion)
          NavigationLink("Разрешения") { PermissionDetails() }
          ForEach(model.audit.indices, id: \.self) { i in Text(model.audit[i]) }
        }
      }.navigationTitle("Настройки")
        .onChange(of: phase) { _, state in if state != .active { key = "" } }
        .onDisappear { key = "" }
        .fileExporter(
          isPresented: $exporting, document: backup, contentType: .json,
          defaultFilename: "Jarvis-memory"
        ) { result in
          backup = nil
          if case .failure = result { model.notice = "Файл не сохранён." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
          Task {
            do {
              let url = try result.get()
              let copy = try await readBackup(url)
              model.ask(
                "Заменить память? Записей в файле — \(copy.entries.count), диалогов — \(copy.turns.count).",
                erase: true
              ) { yes in
                if yes { Task { await model.update(.replace(copy)) } }
              }
            } catch { model.notice = "Не удалось прочитать файл Jarvis." }
          }
        }
    }
    // Present from the persistent settings screen, outside the lazy Form rows.
    .sheet(isPresented: $previewingCircle) { CirclePreview(model: model) }
  }

  private var groqSettings: some View {
    Section {
      Text("Groq • только Free Plan").font(.headline).accessibilityIdentifier("groqPlan")
      Text(GroqConfig.model).font(.footnote.monospaced())
      Text(
        "Проверьте тариф организации, которой принадлежит ключ. Jarvis не может определить его автоматически. На платном тарифе Groq может списать деньги. Не включайте доступ, если тариф неизвестен или платный."
      )
      .font(.footnote).accessibilityIdentifier("groqWarning")
      Link(
        "Проверить тариф в Groq Console",
        destination: URL(string: "https://console.groq.com/settings/billing/manage")!)
      SecureField("Ключ Groq API", text: $key)
        .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
        .accessibilityIdentifier("groqKey")
      Button(model.hasKey ? "Заменить ключ Groq" : "Сохранить ключ Groq") {
        guard GroqConfig.validKey(key.trimmingCharacters(in: .whitespacesAndNewlines)) else {
          key = ""
          model.notice = "Проверьте формат ключа Groq API."
          return
        }
        model.ask(
          "Сохранить ключ Groq в Keychain на этом iPhone? Доступ к сети потребуется включить отдельно.",
          erase: model.hasKey
        ) { yes in
          defer { key = "" }
          guard yes else { return }
          changeKey(key.trimmingCharacters(in: .whitespacesAndNewlines))
        }
      }.disabled(key.isEmpty).accessibilityIdentifier("groqSave")
      if model.hasKey {
        Button("Удалить ключ Groq", role: .destructive) {
          model.ask("Удалить ключ Groq с этого iPhone и выключить доступ?", erase: true) { yes in
            if yes {
              key = ""
              changeKey(nil)
            }
          }
        }.accessibilityIdentifier("groqDelete")
      }
      Toggle(
        "Разрешить Groq до закрытия",
        isOn: Binding(
          get: { model.cloud },
          set: { enabled in
            guard enabled else {
              model.cloud = false
              return
            }
            guard model.hasKey, !model.cloud else { return }
            model.ask(
              "Вы проверили в Groq Console, что для этого ключа действует бесплатный Free Plan, и разрешаете отправлять текст в Groq до закрытия приложения? Если нет, выберите «Отмена»."
            ) { confirmed in
              model.cloud = confirmed && model.hasKey && KeyStore.read() != nil
            }
          }
        )
      ).disabled(!model.hasKey).accessibilityIdentifier("groqEnable")
      if model.performance.mode == .eco {
        LabeledContent("Краткие ответы", value: "Включены в экономичном режиме")
      } else {
        Toggle("Краткие ответы", isOn: $model.brief)
      }
      Text(
        "Запущено запросов Groq за сеанс — \(model.requests), без учёта повторов. Точный остаток квоты неизвестен."
      )
      .font(.footnote)
      Text(model.apiState).accessibilityIdentifier("groqState")
    }
  }

  private func changeKey(_ value: String?) {
    model.cloud = false
    let updated = KeyStore.set(value)
    model.hasKey = KeyStore.read() != nil
    if !updated {
      model.notice =
        value == nil ? "Не удалось удалить ключ Groq." : "Не удалось записать ключ Groq."
    }
  }

}

// Enumerating voices and asking system services about permissions may block on
// first use. Neither service is needed to render the settings or use local text.
private struct VoiceSelection: View {
  @Bindable var model: Assistant
  @State private var voices = [AVSpeechSynthesisVoice]()
  var body: some View {
    Form {
      Picker("Голос", selection: $model.voice) {
        Text("Системный").tag("")
        ForEach(voices, id: \.identifier) { voice in
          Text(voice.name).tag(voice.identifier)
        }
      }.pickerStyle(.inline)
    }
    .navigationTitle("Голос")
    .task { voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ru") } }
  }
}

private struct PermissionDetails: View {
  @Environment(\.scenePhase) private var phase
  @State private var permissions = [String]()
  var body: some View {
    List {
      ForEach(permissions, id: \.self) { Text($0) }
      Button("Разрешения в iOS") {
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
      }
    }.navigationTitle("Разрешения")
      .onChange(of: phase, initial: true) { _, state in
        if state == .active { refreshPermissions() }
      }
  }

  private func refreshPermissions() {
    func event(_ type: EKEntityType) -> String {
      switch EKEventStore.authorizationStatus(for: type) {
      case .fullAccess: return "полный доступ"
      case .writeOnly: return "только запись"
      case .notDetermined: return "нет решения"
      default: return "нет доступа"
      }
    }
    let mic = AVAudioApplication.shared.recordPermission
    let speech = SFSpeechRecognizer.authorizationStatus()
    let alarm = AlarmManager.shared.authorizationState
    permissions = [
      "Микрофон • " + (mic == .granted ? "разрешён" : mic == .denied ? "запрещён" : "нет решения"),
      "Речь • "
        + (speech == .authorized
          ? "разрешена" : speech == .notDetermined ? "нет решения" : "нет доступа"),
      "Календарь • " + event(.event),
      "Напоминания • " + event(.reminder),
      "Сигналы • "
        + (alarm == .authorized
          ? "разрешены" : alarm == .notDetermined ? "нет решения" : "нет доступа"),
    ]
  }
}


private func readBackup(_ url: URL) async throws -> Memory {
  let scope = url.startAccessingSecurityScopedResource()
  defer { if scope { url.stopAccessingSecurityScopedResource() } }
  let handle = try FileHandle(forReadingFrom: url)
  defer { try? handle.close() }
  return try Memory.decode(handle.read(upToCount: Memory.maxBytes + 1) ?? Data())
}
