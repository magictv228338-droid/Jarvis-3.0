import AVFoundation
import UIKit

@MainActor enum Device {
  private static var display: UIScreen? {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first {
        $0.activationState == .foregroundActive && $0.windows.contains(where: { $0.isKeyWindow })
      }?.screen
  }
  private static func battery() -> Int? {
    let device = UIDevice.current
    let previous = device.isBatteryMonitoringEnabled
    device.isBatteryMonitoringEnabled = true
    defer { device.isBatteryMonitoringEnabled = previous }
    let fraction = device.batteryLevel
    guard (0...1).contains(fraction) else { return nil }
    return Int((fraction * 100).rounded())
  }
  static func perform(_ step: DeviceStep) -> Outcome {
    guard UIApplication.shared.applicationState == .active else {
      return Outcome(.denied, "Вернитесь в приложение для выполнения команды.")
    }
    switch step {
    case .time: return Outcome(.success, Date().local)
    case .battery:
      guard let percent = battery() else {
        return Outcome(.unsupported, "Уровень заряда недоступен.")
      }
      return Outcome(.success, "Заряд \(percent)%.")
    case .report:
      let charge = battery().map { "\($0)%" } ?? "нет данных"
      let light = display.map { "\(Int(($0.brightness * 100).rounded()))%" } ?? "нет данных"
      return Outcome(
        .success,
        "\(Date().local). Заряд \(charge), яркость \(light). iOS \(UIDevice.current.systemVersion)."
      )
    case .brightness(let n):
      guard (0...100).contains(n), let screen = display else {
        return Outcome(.unsupported, "Экран недоступен.")
      }
      screen.brightness = CGFloat(n) / 100
      let actual = Int((screen.brightness * 100).rounded())
      return Outcome(
        abs(actual - n) <= 1 ? .success : .error, "Яркость после запроса — \(actual)%.")
    case .torch(let on):
      let mode: AVCaptureDevice.TorchMode = on ? .on : .off
      guard
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
        device.hasTorch, device.isTorchAvailable, device.isTorchModeSupported(mode)
      else { return Outcome(.unsupported, "Фонарик недоступен. Проверьте Пункт управления.") }
      do {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if on {
          try device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
        } else {
          device.torchMode = .off
        }
        guard device.torchMode == mode else {
          return Outcome(.error, "Не удалось изменить режим фонарика.")
        }
        return Outcome(.success, on ? "Фонарик включён." : "Фонарик выключен.")
      } catch { return Outcome(.error, "Фонарик занят или недоступен.") }
    }
  }
}
