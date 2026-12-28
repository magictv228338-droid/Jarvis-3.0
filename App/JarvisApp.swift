import AVFoundation
import Combine
import SwiftUI

@main @MainActor struct JarvisApp: App {
  @State private var model = JarvisRuntime.assistant
  @State private var tab = 0
  @Environment(\.scenePhase) private var phase
  @State private var activation = Activation.shared

  private func activateIfReady() {
    guard let target = activation.queue.consume(active: phase == .active) else { return }
    tab = 0
    if target == .voice && model.tool == nil && !model.busy && model.prompt == nil
      && model.notice == nil
      && model.draft.isEmpty
    {
      model.listen()
    }
  }

  var body: some Scene {
    WindowGroup {
      TabView(selection: $tab) {
        AssistantView(model: model).tabItem { Label("Ассистент", systemImage: "waveform") }.tag(0)
        HistoryView(model: model).tabItem { Label("История", systemImage: "clock") }.tag(1)
        EntriesView(model: model).tabItem { Label("Записи", systemImage: "checklist") }.tag(2)
        SettingsView(model: model).tabItem {
          Label("Настройки", systemImage: "slider.horizontal.3")
        }.tag(3)
      }
      .modifier(DeviceEvents(model: model))
      .allowsHitTesting(!model.circleVisible)
      .accessibilityHidden(model.circleVisible)
      .overlay {
        if model.circleVisible { VoiceScreen(model: model) }
      }
      .preferredColorScheme(.dark).tint(.cyan)
      .onAppear { model.refreshRoute() }
      .onChange(of: activation.queue.change, initial: true) { _, _ in activateIfReady() }
      .onOpenURL { url in activation.queue.handle(url) }
      .onChange(of: model.entriesRequest) { _, _ in tab = 2 }
      .onChange(of: tab) { _, value in if value != 0 { model.stop() } }
      .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
        .receive(on: RunLoop.main))
      { note in
        let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
        guard type != AVAudioSession.InterruptionType.ended.rawValue else { return }
        if model.busy || model.speaking || model.dialogue { model.stop() }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(
          on: RunLoop.main)
      ) { note in
        let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
        model.refreshRoute(
          disconnected: reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue)
      }
      .onChange(of: phase) { _, p in
        if p == .active {
          model.refreshRoute()
          activateIfReady()
        }
        if p == .background {
          activation.queue.cancel()
          model.tool = nil
        }
        if p == .background || (p != .active && model.stopOnInactive) {
          model.stop()
        }
      }
      .alert(
        "Подтверждение", isPresented: Binding(get: { model.prompt != nil }, set: { _ in }),
        presenting: model.prompt
      ) { p in
        Button("Отмена", role: .cancel) { model.resolve(p, false) }
        Button("Подтвердить", role: p.destructive ? .destructive : nil) { model.resolve(p, true) }
      } message: { p in
        Text(p.text)
      }
      .alert(
        "Jarvis",
        isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
      ) {
        Button("Закрыть") { model.notice = nil }
      } message: {
        Text(model.notice ?? "")
      }
    }
  }
}
