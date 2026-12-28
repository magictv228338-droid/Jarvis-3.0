import Foundation
import SwiftUI

private let stageBackground = Color(red: 4.0 / 255, green: 13.0 / 255, blue: 28.0 / 255)

private struct CanvasPainter: OrbPainter {
  private var context: GraphicsContext
  private var path = Path()

  init?(_ context: GraphicsContext, _ size: CGSize) {
    let side = min(size.width, size.height)
    guard side > 0 else { return nil }
    self.context = context
    self.context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
    self.context.scaleBy(x: side, y: side)
  }

  mutating func begin(_ points: [CGPoint]) {
    path = Path()
    path.addLines(points)
  }

  mutating func ticks(_ points: [CGPoint]) {
    path = Path()
    for i in stride(from: 0, to: points.count, by: 2) {
      path.move(to: points[i])
      path.addLine(to: points[i + 1])
    }
  }

  mutating func stroke(_ width: Double, _ rgb: Int, _ opacity: Double) {
    let ink = Color(
      .sRGB, red: Double((rgb >> 16) & 255) / 255,
      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255,
      opacity: opacity)
    context.stroke(
      path, with: .color(ink),
      style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round))
  }
}

// The dial lives outside TimelineView. Two paths replace up to 96 separate tick strokes.
private struct DialLayer: View, Equatable {
  let detail: OrbDetail
  let tint: Int

  var body: some View {
    Canvas { context, size in
      guard var painter = CanvasPainter(context, size) else { return }
      let dial = OrbGeometry.dial(detail)
      painter.begin(dial.rim)
      painter.stroke(0.0014, 0x317DB0, 0.46)
      painter.ticks(dial.minor)
      painter.stroke(0.0016, 0x409EC6, 0.48)
      painter.ticks(dial.major)
      painter.stroke(0.0034, tint, 0.82)
    }
  }
}

private struct RibbonLayer: View, Equatable {
  let schedule: OrbSchedule
  let detail: OrbDetail
  let state: OrbState
  let level: Double
  let time: Double

  var body: some View {
    Canvas { context, size in
      guard var painter = CanvasPainter(context, size) else { return }
      OrbGeometry.render(
        schedule: schedule, detail: detail, state: state, level: level, time: time, into: &painter)
    }
  }
}

private struct VoiceOrb: View {
  let model: Assistant
  let state: OrbState
  var preview = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  @State private var visible = false

  var body: some View {
    let policy = model.performance
    let detail: OrbDetail = policy.mode == .maximum ? .full : policy.mode == .eco ? .minimal : .standard
    let schedule = OrbSchedule.resolve(
      visible: visible && (preview || model.circleVisible) && !policy.critical,
      active: scenePhase == .active, reduceMotion: reduceMotion, state: state,
      quiet: !preview && state == .listening && model.orbQuiet, fps: policy.fps)
    let wantsLevel = state == .listening && schedule != .hidden && schedule != .still
    ZStack {
      Color.clear
      if schedule != .hidden {
        DialLayer(detail: detail, tint: state.tint).equatable()
        if case .moving(let fps) = schedule {
          TimelineView(.animation(minimumInterval: 1.0 / Double(fps))) { tick in
            RibbonLayer(
              schedule: schedule, detail: detail, state: state,
              level: preview ? 0.62 : (wantsLevel ? model.level : 0),
              time: tick.date.timeIntervalSinceReferenceDate)
          }
        } else {
          RibbonLayer(schedule: .still, detail: detail, state: state, level: 0, time: 0).equatable()
        }
      } else if policy.critical && scenePhase == .active {
        Circle().stroke(Color.cyan.opacity(0.6), lineWidth: 1).padding(24)
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityHidden(true)
    .scaleEffect(visible || reduceMotion || !policy.animate ? 1 : 0.78)
    .opacity(visible ? 1 : 0)
    .onScrollVisibilityChange(threshold: 0.01) { isVisible in
      let animate = isVisible && policy.animate && !reduceMotion
      withAnimation(animate ? .easeOut(duration: 0.23) : nil) { visible = isVisible }
    }
    .onChange(of: wantsLevel, initial: true) { _, value in
      if !preview { model.setOrbVisible(value) }
    }
    .onDisappear {
      visible = false
      if !preview { model.setOrbVisible(false) }
    }
  }
}

struct VoiceDisplaySettings: View {
  @Bindable var model: Assistant
  let showPreview: () -> Void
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
        showPreview()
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
  }
}

struct CirclePreview: View {
  let model: Assistant
  @Environment(\.dismiss) private var dismiss
  @State private var state = OrbState.listening
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Голосовой круг").font(.headline).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("Закрыть") { dismiss() }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("closeCircle")
      }
      .padding()
      ScrollView {
        VStack(spacing: 18) {
          VoiceOrb(model: model, state: state, preview: true).frame(maxWidth: 310)
          Picker("Состояние", selection: $state) {
            Text("Слушаю").tag(OrbState.listening)
            Text("Думаю").tag(OrbState.thinking)
            Text("Говорю").tag(OrbState.speaking)
          }.pickerStyle(.menu)
          Text("Предпросмотр без микрофона и сети.")
            .font(.callout).foregroundStyle(.secondary)
            .accessibilityIdentifier("circlePreviewInfo")
        }.frame(maxWidth: .infinity).padding()
      }
    }
    .background(stageBackground.ignoresSafeArea())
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
          VoiceOrb(model: model, state: state)
            .frame(maxWidth: vertical == .compact || typeSize.isAccessibilitySize ? 172 : 310)
            .transition(
              reduceMotion || !model.performance.animate ? .identity
                : .scale(scale: 0.84).combined(with: .opacity))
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
