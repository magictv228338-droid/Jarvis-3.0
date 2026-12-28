import Foundation

// Only a port class is needed. No device names, MAC addresses or other identifiers.
enum VoiceOutput: String, Sendable, CaseIterable {
  case headphones, bluetooth, usb, speaker, external, unknown

  var headphoneRoute: Bool {
    switch self {
    case .headphones, .bluetooth, .usb: true
    case .speaker, .external, .unknown: false
    }
  }

  var title: String {
    switch self {
    case .headphones: "Наушники"
    case .bluetooth: "Bluetooth"
    case .usb: "USB-аудио"
    case .speaker: "iPhone"
    case .external: "Внешний выход"
    case .unknown: "Выход пока не определён"
    }
  }
}

enum VoiceDisplayMode: String, Sendable, CaseIterable {
  case voiceOnly, circle, automatic
  static let storageKey = "voice.display.v1"
  static func saved(in defaults: UserDefaults) -> Self {
    defaults.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .voiceOnly
  }
  var title: String {
    switch self {
    case .voiceOnly: "Только голос"
    case .circle: "Круг"
    case .automatic: "Авто"
    }
  }
  var symbol: String {
    switch self {
    case .voiceOnly: "eye.slash"
    case .circle: "circle.dotted"
    case .automatic: "headphones"
    }
  }
  func usesCircle(on route: VoiceOutput) -> Bool {
    switch self {
    case .voiceOnly: false
    case .circle: true
    case .automatic: !route.headphoneRoute
    }
  }
}

struct VoiceRouting {
  private(set) var output = VoiceOutput.unknown

  // An empty output list during a category change must not briefly reveal the screen.
  // Return true if a personal route was lost and the caller must stop audio.
  mutating func change(to next: VoiceOutput, disconnected: Bool = false) -> Bool {
    let previous = output
    if next != .unknown || disconnected { output = next }
    return disconnected || (previous.headphoneRoute && !output.headphoneRoute)
  }
}
