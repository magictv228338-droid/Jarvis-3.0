import Foundation

// Durations only. No prompts, timestamps or request identifiers leave the controller.
struct Latency {
  enum Metric: String, CaseIterable {
    case recognition = "От начала записи до результата распознавания, включая фразу"
    case playback = "От запроса Groq до события начала синтеза"
    case complete = "До полного ответа Groq"
    case firstText = "От начала запроса Groq до первого текста"
    case firstUtterance = "От начала запроса Groq до передачи первой фразы синтезатору"
    case microphone = "От запуска команды до записи"
    case local = "От распознавания до локального ответа без подтверждения"
    case action = "От подтверждения до результата локального действия"
  }
  private var values: [Metric: [Double]] = [:]
  mutating func record(
    _ metric: Metric, from start: TimeInterval,
    to end: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) {
    let ms = (end - start) * 1000
    guard ms.isFinite, ms >= 0 else { return }
    values[metric, default: []].append(ms)
    if values[metric, default: []].count > 100 { values[metric]?.removeFirst() }
  }
  func last(_ metric: Metric) -> String {
    guard let value = values[metric]?.last else { return "Нет данных" }
    return String(format: "%.1f мс", value)
  }
  func summary(_ metric: Metric) -> String {
    let v = (values[metric] ?? []).sorted()
    guard !v.isEmpty else { return "Ещё нет измерений" }
    guard v.count >= 20 else { return "Измерений для расчёта — \(v.count) из 20" }
    func rank(_ p: Int) -> String {
      let i = (v.count * p + 99) / 100 - 1
      return String(format: "%.1f", v[i]).replacingOccurrences(of: ".", with: ",")
    }
    return "\(v.count) измерений • p50 \(rank(50)) мс • p95 \(rank(95)) мс"
  }
}
