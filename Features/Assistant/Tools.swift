import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import Translation
import Vision

struct LocalToolView: View {
  let tool: LocalTool
  let fill: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      Group {
        switch tool {
        case .examples:
          List {
            Text(
              "Нажмите на фразу, чтобы подставить её в поле ввода. Проверьте текст перед отправкой."
            ).font(.footnote)
            ForEach(LocalTool.catalog.indices, id: \.self) { i in
              let group = LocalTool.catalog[i]
              Section(group.0) {
                ForEach(group.1, id: \.self) { line in
                  Button {
                    fill(line)
                    dismiss()
                  } label: {
                    Text(line).multilineTextAlignment(.leading).fixedSize(
                      horizontal: false, vertical: true)
                  }
                }
              }
            }
          }.navigationTitle("Команды")
        case .scan: ScreenshotText()
        case .translate(let text): EnglishTranslation(text: text)
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Закрыть") { dismiss() } } }
    }.preferredColorScheme(.dark)
  }
}

private enum ImageText {
  enum Issue: Error { case invalid, language }
  static func recognize(_ data: Data) async throws -> String {
    try Task.checkCancellation()
    guard data.count <= 20_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil)
    else {
      throw Issue.invalid
    }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 3200,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      throw Issue.invalid
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    let supported = try request.supportedRecognitionLanguages()
    let selected = ["ru-RU", "en-US"].filter { supported.contains($0) }
    guard selected.contains("ru-RU") else { throw Issue.language }
    request.recognitionLanguages = selected
    request.usesLanguageCorrection = true
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    try Task.checkCancellation()
    let lines = request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
    return String(lines.joined(separator: "\n").prefix(10000))
  }
}

private struct ScreenshotText: View {
  @State private var item: PhotosPickerItem?
  @State private var output = ""
  @State private var busy = false
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text(
          "Сделайте снимок экрана и выберите его ниже. Jarvis распознает текст на устройстве. Изображение и текст не попадут в историю или Groq."
        )
        Text(
          "Если оригинал в iCloud, «Фото» может загрузить его. Выберите снимок без паролей и кодов."
        ).font(.footnote).foregroundStyle(.secondary)
        PhotosPicker(selection: $item, matching: .images) {
          Label("Выбрать снимок", systemImage: "photo")
        }.buttonStyle(.borderedProminent).disabled(busy)
        if busy { ProgressView("Распознаю текст…") }
        Text(verbatim: output).textSelection(.enabled).privacySensitive()
      }.frame(maxWidth: .infinity, alignment: .leading).padding()
    }.navigationTitle("Текст со снимка")
      .task(id: item) {
        guard let item else { return }
        busy = true
        output = ""
        defer { busy = false }
        do {
          guard let data = try await item.loadTransferable(type: Data.self) else {
            throw ImageText.Issue.invalid
          }
          let text = try await ImageText.recognize(data)
          output = text.isEmpty ? "Текст не найден." : text
        } catch ImageText.Issue.language {
          output = "Русское распознавание недоступно на устройстве."
        } catch {
          if !Task.isCancelled {
            output = "Не удалось прочитать снимок. Попробуйте другое изображение до 20 МБ."
          }
        }
      }
  }
}

private struct EnglishTranslation: View {
  let text: String
  @State private var configuration: TranslationSession.Configuration?
  @State private var output = ""
  @State private var problem = ""
  @State private var busy = false
  @State private var synth = AVSpeechSynthesizer()
  @Environment(\.scenePhase) private var phase
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text("Русский → English").font(.headline)
        Text(verbatim: text).textSelection(.enabled).privacySensitive()
        Text(
          "Перевод Apple на устройстве. При первом запуске iOS может предложить загрузить языки."
        ).font(.footnote).foregroundStyle(.secondary)
        Button("Перевести") {
          synth.stopSpeaking(at: .immediate)
          busy = true
          output = ""
          problem = ""
          if configuration == nil {
            configuration = .init(
              source: Locale.Language(identifier: "ru"), target: Locale.Language(identifier: "en"))
          } else {
            configuration?.invalidate()
          }
        }.buttonStyle(.borderedProminent).disabled(busy)
        if busy { ProgressView("Перевожу…") }
        if !problem.isEmpty { Text(problem) }
        if !output.isEmpty {
          Text(verbatim: output).font(.title3).textSelection(.enabled).privacySensitive()
          Button("Озвучить по-английски") {
            guard let voice = AVSpeechSynthesisVoice(language: "en-US") else {
              problem = "Английский голос недоступен."
              return
            }
            synth.stopSpeaking(at: .immediate)
            let phrase = AVSpeechUtterance(string: output)
            phrase.voice = voice
            synth.speak(phrase)
          }
          Button("Остановить озвучку") { synth.stopSpeaking(at: .immediate) }
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding()
    }.navigationTitle("Перевод")
      .translationTask(configuration) { session in
        defer { busy = false }
        do {
          let reply = try await session.translate(text)
          if !Task.isCancelled { output = reply.targetText }
        } catch { problem = "Перевод не выполнен. Проверьте языки в приложении «Перевод»." }
      }
      .onDisappear { synth.stopSpeaking(at: .immediate) }
      .onChange(of: phase) { _, state in if state != .active { synth.stopSpeaking(at: .immediate) }
      }
  }
}
