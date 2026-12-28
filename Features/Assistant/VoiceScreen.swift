import Combine
import Foundation
import SwiftUI

private let stageBackground = Color(red: 4.0 / 255, green: 13.0 / 255, blue: 28.0 / 255)

private struct VoiceOrb: View {
  let state: OrbState
  let level: Double
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
  @State private var visible = false

  var body: some View {
    let paused = !visible || scenePhase != .active || state == .paused || reduceMotion
    TimelineView(.animation(minimumInterval: lowPower ? 1.0 / 12.0 : 1.0 / 24.0, paused: paused)) {
      tick in
      let time = paused ? 0.0 : tick.date.timeIntervalSinceReferenceDate
      let energy = reduceMotion ? 0.0 : level
      Canvas { context, size in
        let side = min(size.width, size.height)
        guard side > 0 else { return }
        context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
        context.scaleBy(x: side, y: side)
        for stroke in OrbGeometry.strokes(state: state, level: energy, time: time) {
          var path = Path()
          path.addLines(stroke.points)
          let rgb = stroke.rgb
          let ink = Color(
            .sRGB, red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255,
            opacity: stroke.opacity)
          context.stroke(
            path, with: .color(ink),
            style: StrokeStyle(lineWidth: CGFloat(stroke.width), lineCap: .round, lineJoin: .round))
        }
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityHidden(true)
    .scaleEffect(visible || reduceMotion ? 1 : 0.78)
    .opacity(visible || reduceMotion ? 1 : 0)
    .onAppear {
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.23)) { visible = true }
    }
    .onDisappear { visible = false }
    .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
      lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }
  }
}

struct VoiceDisplaySettings: View {
  @Bindable var model: Assistant
  @State private var preview = false
  var body: some View {
    Section {
      ForEach(VoiceDisplayMode.allCases, id: \.rawValue) { mode in
        let selected = model.displayMode == mode
        Button {
          model.displayMode = mode
        } label: {
          HStack {
            Label(mode.title, systemImage: mode.symbol)
              .foregroundStyle(selected ? Color.cyan : Color.primary)
            Spacer()
            if selected { Image(systemName: "checkmark").fontWeight(.semibold) }
          }
          .contentShape(Rectangle())
        }
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("voiceMode." + mode.rawValue)
      }
      Button {
        preview = true
      } label: {
        Label("Посмотреть круг", systemImage: "waveform.circle")
      }.accessibilityIdentifier("previewCircle")
      if model.displayMode == .automatic {
        Text(
          model.output.title + " · "
            + (model.displayMode.usesCircle(on: model.output) ? "Круг" : "Только голос")
        )
        .font(.subheadline)
      }
    } header: {
      Text("Голосовой экран")
    } footer: {
      VStack(alignment: .leading, spacing: 6) {
        switch model.displayMode {
        case .voiceOnly:
          Text(
            "«Слушать одну команду в Jarvis» принимает фразу через iOS без запроса на открытие приложения. В самом Jarvis реплики скрыты. После разговора нажмите «Показать ответ»."
          )
        case .circle:
          Text(
            "Для показа круга iOS может предложить открыть Jarvis. В приложении круг появляется при голосовой команде и в диалоге."
          )
        case .automatic:
          Text(
            "С наушниками, Bluetooth или USB одна команда работает через iOS без запроса на открытие Jarvis. Колонка тоже может определяться как наушники. Через динамик iPhone включается «Круг»."
          )
        }
        Text(
          "«Спросить без открытия» принимает одну фразу через Siri или текст из «Команд». Для запуска без микрофона задайте текст заранее и используйте кнопку действия. При голосовом вызове iOS показывает индикатор."
        )
        if model.displayMode != .circle && !model.readAloud {
          Text("Озвучка в Jarvis выключена. Включите её ниже, чтобы слышать ответы.")
            .foregroundStyle(.orange)
        }
      }
    }
    .sheet(isPresented: $preview) { CirclePreview() }
  }
}

private struct CirclePreview: View {
  @Environment(\.dismiss) private var dismiss
  @State private var state = OrbState.listening
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 18) {
          VoiceOrb(state: state, level: 0.62).frame(maxWidth: 310)
          Picker("Состояние", selection: $state) {
            Text("Слушаю").tag(OrbState.listening)
            Text("Думаю").tag(OrbState.thinking)
            Text("Говорю").tag(OrbState.speaking)
          }.pickerStyle(.menu)
          Text("Предпросмотр без микрофона и сети.")
            .font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding()
      }
      .background(stageBackground.ignoresSafeArea())
      .navigationTitle("Голосовой круг")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Закрыть") { dismiss() }.accessibilityIdentifier("closeCircle")
        }
      }
    }
    .preferredColorScheme(.dark)
  }
}

struct VoiceSessionStatus: View {
  let model: Assistant
  private var microphoneStatus: String {
    if model.muted { return "Микрофон выключен" }
    if model.watching { return "Скажите «Джарвис» или «стоп», чтобы перебить" }
    if model.microphone { return "Распознаю речь на iPhone" }
    return "Микрофон не активен"
  }
  private var status: String {
    if model.muted && !model.speaking && !model.busy { return "Пауза" }
    return model.phase.rawValue
  }
  var body: some View {
    VStack(spacing: 10) {
      Text(status).font(.title2.bold()).accessibilityIdentifier("voiceStatus")
      Label(
        microphoneStatus,
        systemImage: model.microphone || model.watching ? "mic.fill" : "mic.slash"
      )
      .font(.callout)
      .foregroundStyle(model.microphone || model.watching ? Color.orange : Color.secondary)
      .accessibilityIdentifier("dialogueMicrophone")
      if model.dialogue {
        Text("Диалог · в Groq передаётся текст облачных вопросов")
          .font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}

struct VoiceSessionControls: View {
  let model: Assistant
  var body: some View {
    HStack(spacing: 16) {
      if model.dialogue {
        control(
          model.muted ? "mic.slash.fill" : "mic.fill",
          model.muted ? "Включить микрофон" : "Выключить микрофон", model.toggleMic)
        control(
          model.silent ? "speaker.slash.fill" : "speaker.wave.2.fill",
          model.silent ? "Включить звук" : "Выключить звук", model.toggleSpeaker)
        if model.canInterrupt {
          control("hand.raised.fill", "Перебить", model.interruptAnswer)
            .accessibilityIdentifier("interruptAnswer")
        }
      }
      Button(role: .destructive) {
        model.stop()
      } label: {
        Image(systemName: "stop.fill").font(.title3).foregroundStyle(.white)
          .frame(width: 56, height: 56).background(Color.red, in: Circle())
      }.accessibilityLabel("Стоп").accessibilityIdentifier("voiceStop")
    }
    .buttonStyle(.plain).padding(.vertical, 12)
    .accessibilityAction(.escape) { model.stop() }
  }
  private func control(_ icon: String, _ title: String, _ action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      Image(systemName: icon).font(.title3)
        .frame(width: 48, height: 48).background(Color.white.opacity(0.13), in: Circle())
    }.accessibilityLabel(title)
  }
}

// Only the circle uses an overlay. In voice-only mode AssistantView keeps its own layout.
struct VoiceScreen: View {
  let model: Assistant
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.verticalSizeClass) private var vertical

  private var state: OrbState {
    if model.speaking { return .speaking }
    if model.microphone { return .listening }
    if model.phase == .thinking || model.phase == .acting { return .thinking }
    return .paused
  }
  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(spacing: 16) {
          Text("JARVIS").font(.caption.monospaced().bold()).tracking(5).foregroundStyle(.cyan)
          VoiceOrb(state: state, level: model.microphone ? model.level : 0)
            .frame(maxWidth: vertical == .compact || typeSize.isAccessibilitySize ? 172 : 310)
            .transition(reduceMotion ? .identity : .scale(scale: 0.84).combined(with: .opacity))
          VoiceSessionStatus(model: model)
          if !model.question.isEmpty { Text(model.question).foregroundStyle(.secondary) }
          if !model.reply.isEmpty {
            Text(model.reply).font(.title3).textSelection(.enabled).accessibilityIdentifier(
              "voiceReply")
          }
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .frame(maxWidth: .infinity).multilineTextAlignment(.center)
      }
      VoiceSessionControls(model: model)
    }
    .background(stageBackground.ignoresSafeArea())
    .accessibilityAction(.escape) { model.stop() }
  }
}
