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
          Text("JARVIS  /  3.0").font(.caption.monospaced()).tracking(4).foregroundStyle(.cyan)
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
  @State private var editing: UUID?
  var body: some View {
    NavigationStack {
      List {
        Section(editing == nil ? "Новая запись" : "Изменение") {
          TextField("Текст", text: $text, axis: .vertical)
          Toggle("Задача", isOn: $task)
          Button("Сохранить") {
            model.ask("Сохранить «\(text)»?") { yes in
              guard yes else { return }
              if model.update({ m in
                if let editing, let i = m.entries.firstIndex(where: { $0.id == editing }) {
                  m.entries[i].text = text
                  m.entries[i].task = task
                  if task { m.entries[i].fact = nil }
                  if !task { m.entries[i].done = false }
                } else {
                  m.entries.insert(Entry(text: text, task: task), at: 0)
                }
              }) {
                reset()
              }
            }
          }.disabled(!Router.safe(text))
          if editing != nil { Button("Отменить правку") { reset() } }
        }
        ForEach(model.memory.search(query)) { row in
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
                    model.update { m in
                      if let i = m.entries.firstIndex(where: { $0.id == row.id }) {
                        m.entries[i].done.toggle()
                      }
                    }
                  }
                }
              }
            }
            Button("Изменить") {
              editing = row.id
              text = row.text
              task = row.task
            }
            Button("Удалить", role: .destructive) {
              model.ask("Удалить «\(row.text)»?", erase: true) { yes in
                if yes {
                  model.update { $0.entries.removeAll { $0.id == row.id } }
                  if editing == row.id { reset() }
                }
              }
            }
          }.buttonStyle(.borderless)
        }
      }.navigationTitle("Записи").searchable(text: $query, prompt: "Найти запись")
    }
  }
  func reset() {
    text = ""
    editing = nil
    task = false
  }
}

struct HistoryView: View {
  @Bindable var model: Assistant
  var body: some View {
    NavigationStack {
      List {
        Toggle("Сохранять диалоги", isOn: $model.history)
        Text("Здесь сохраняются текстовые реплики. Записей аудио нет.").font(.footnote)
        ForEach(model.memory.turns) { t in
          VStack(alignment: .leading, spacing: 8) {
            Text(t.created.local).font(.caption)
            Text(t.question).bold()
            Text(t.reply)
            Button("Удалить диалог", role: .destructive) {
              model.ask("Удалить выбранный диалог?", erase: true) { yes in
                if yes { model.update { $0.turns.removeAll { $0.id == t.id } } }
              }
            }
          }
        }
        Button("Очистить историю", role: .destructive) {
          model.ask("Удалить всю историю?", erase: true) { yes in
            if yes { model.update { $0.turns = [] } }
          }
        }
      }.navigationTitle("История")
    }
  }
}

struct Backup: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  var bytes: Data
  init(_ memory: Memory) throws { bytes = try memory.encode() }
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
  @State private var permissions = [String]()
  @State private var key = ""
  @State private var previewingCircle = false
  @State private var exporting = false
  @State private var importing = false
  @State private var backup: Backup?
  var body: some View {
    NavigationStack {
      Form {
        VoiceDisplaySettings(model: model) { previewingCircle = true }
        groqSettings
        Section("Речь на устройстве") {
          Toggle("Озвучивать голосовые ответы", isOn: $model.readAloud)
          Picker("Голос", selection: $model.voice) {
            Text("Системный").tag("")
            ForEach(
              AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ru") },
              id: \.identifier
            ) { voice in
              Text(voice.name).tag(voice.identifier)
            }
          }
          Text(
            "В самом Jarvis распознавание и озвучка выполняются на iPhone. Если локальное распознавание недоступно, введите текст. В режиме «Диалог» Groq получает текст облачных вопросов."
          ).font(.footnote)
        }
        Section("Локальные данные") {
          Button("Экспорт JSON") {
            model.ask("Экспортировать записи и историю без шифрования? Выберите защищённое место.")
            { yes in
              if yes {
                do {
                  backup = try Backup(model.memory)
                  exporting = true
                } catch { model.notice = "Ошибка экспорта." }
              }
            }
          }
          Button("Импорт JSON") { importing = true }
          Button("Стереть историю и записи", role: .destructive) {
            model.ask("Удалить историю и все записи без восстановления?", erase: true) { yes in
              if yes {
                model.update { $0 = Memory() }
                model.question = ""
                model.reply = ""
              }
            }
          }
        }
        Section("Скорость за этот запуск") {
          ForEach(Latency.Metric.allCases, id: \.self) { metric in
            VStack(alignment: .leading, spacing: 4) {
              Text(metric.rawValue)
              Text(model.latency.summary(metric)).font(.footnote).foregroundStyle(.secondary)
            }
          }
          Text(
            "До 100 замеров каждого типа без текста и звука. Разрешения могут замедлить первый запуск. Это не время до слышимого звука."
          ).font(.footnote)
        }
        Section("Диагностика") {
          Text("iOS " + UIDevice.current.systemVersion)
          ForEach(permissions, id: \.self) { Text($0) }
          Button("Разрешения в iOS") {
            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
          }
          ForEach(model.audit.indices, id: \.self) { i in Text(model.audit[i]) }
        }
      }.navigationTitle("Настройки")
        .onAppear { refreshPermissions() }
        .onChange(of: phase) { _, state in
          if state == .active { refreshPermissions() } else { key = "" }
        }
        .onDisappear { key = "" }
        .fileExporter(
          isPresented: $exporting, document: backup, contentType: .json,
          defaultFilename: "Jarvis-memory"
        ) { result in
          backup = nil
          if case .failure = result { model.notice = "Файл не сохранён." }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
          do {
            let url = try result.get()
            let scope = url.startAccessingSecurityScopedResource()
            defer { if scope { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let copy = try Memory.decode(handle.read(upToCount: Memory.maxBytes + 1) ?? Data())
            model.ask(
              "Заменить память? Записей в файле — \(copy.entries.count), диалогов — \(copy.turns.count).",
              erase: true
            ) { yes in
              if yes { model.update { $0 = copy } }
            }
          } catch { model.notice = "Не удалось прочитать файл Jarvis." }
        }
    }
    // Present from the persistent settings screen, outside the lazy Form rows.
    .sheet(isPresented: $previewingCircle) { CirclePreview() }
  }

  private var groqSettings: some View {
    Section("Groq • только Free Plan") {
      Text(GroqConfig.model).font(.footnote.monospaced())
      Text(
        "Проверьте тариф организации, которой принадлежит ключ. Jarvis не может определить его автоматически. На платном тарифе Groq может списать деньги. Не включайте доступ, если тариф неизвестен или платный."
      )
      .font(.footnote)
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
      Toggle("Краткие ответы", isOn: $model.brief)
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
