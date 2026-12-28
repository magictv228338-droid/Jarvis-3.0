import SwiftUI
import Combine

struct DeviceEvents: ViewModifier {
  let model: Assistant
  @Environment(\.scenePhase) private var phase
  private let center = NotificationCenter.default

  private func refresh(_ active: Bool) {
    let device = UIDevice.current
    if device.isBatteryMonitoringEnabled != active { device.isBatteryMonitoringEnabled = active }
    let system = ProcessInfo.processInfo
    let heat: DeviceConditions.Heat
    switch system.thermalState {
    case .nominal: heat = .nominal
    case .fair: heat = .fair
    case .serious: heat = .serious
    case .critical: heat = .critical
    @unknown default: heat = .unknown
    }
    let level = device.batteryLevel
    model.conditions = DeviceConditions(heat: heat, battery: level >= 0 ? level : nil,
      lowPower: system.isLowPowerModeEnabled, active: active)
  }

  func body(content: Content) -> some View {
    content
      .onChange(of: phase, initial: true) { _, value in
        refresh(value == .active)
        if value == .background { model.purgeCaches() }
      }
      .onReceive(center.publisher(for: ProcessInfo.thermalStateDidChangeNotification)
        .merge(with: center.publisher(for: .NSProcessInfoPowerStateDidChange),
          center.publisher(for: UIDevice.batteryLevelDidChangeNotification))
        .receive(on: RunLoop.main)) { _ in
          if phase == .active { refresh(true) }
        }
      .onReceive(center.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
        .receive(on: RunLoop.main)) { _ in model.purgeCaches() }
  }
}
