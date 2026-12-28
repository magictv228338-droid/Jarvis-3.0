import Foundation

enum PerformanceMode: String, CaseIterable, Sendable {
  case automatic, eco, balanced, maximum
  static let storageKey = "performance.mode.v1"
  static func saved(in defaults: UserDefaults) -> Self {
    defaults.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .automatic
  }
  var title: String {
    switch self {
    case .automatic: "Автоматический"
    case .eco: "Экономичный"
    case .balanced: "Баланс"
    case .maximum: "Максимальный"
    }
  }
}

struct DeviceConditions: Equatable, Sendable {
  enum Heat: String, Sendable {
    case nominal = "Норма", fair = "Повышенная", serious = "Сильный нагрев"
    case critical = "Критическая", unknown = "Нет данных"
  }
  var heat: Heat = .nominal
  var battery: Float?
  var lowPower = false
  var active = true
}

struct PerformancePolicy: Equatable, Sendable {
  let mode: PerformanceMode
  let fps: Int
  let lowPower: Bool
  let critical: Bool
  var animate: Bool { fps > 0 }
  let interruption: Bool

  init(_ choice: PerformanceMode, _ state: DeviceConditions, ecoInterruption: Bool) {
    var target = choice == .automatic ? PerformanceMode.balanced : choice
    lowPower = state.lowPower
    critical = state.heat == .critical
    if state.lowPower || (state.battery.map { $0 >= 0 && $0 < 0.2 } ?? false)
      || critical || state.heat == .serious {
      target = .eco
    } else if state.heat == .fair {
      target = target == .maximum ? .balanced : .eco
    }
    mode = target
    fps = !state.active || critical || state.heat == .serious ? 0
      : target == .maximum ? 30 : target == .balanced ? 24 : 12
    interruption = state.active && !critical && (target != .eco || ecoInterruption)
  }
}
