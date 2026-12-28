import Foundation

// Intentionally separate from model tools. A plan cannot contain URLs, data writes or other plans.
enum DeviceStep: Equatable, Sendable {
  case torch(Bool)
  case brightness(Int)
  case battery, report, time

  var label: String {
    switch self {
    case .torch(true): "Включить фонарик"
    case .torch(false): "Выключить фонарик"
    case .brightness(let n): "Поставить яркость на \(n)%"
    case .battery: "Узнать заряд"
    case .report: "Показать время, заряд, яркость и версию iOS"
    case .time: "Сказать время"
    }
  }

  static func identify(_ text: String) -> Self? {
    if let m = text.wholeMatch(
      of: /(включи|включить|активируй|выключи|отключи|выключить) фонар(?:ь|ик)/)
    {
      return .torch(["включи", "включить", "активируй"].contains(String(m.1)))
    }
    if let m = text.wholeMatch(
      of:
        /(?:(?:поставь|установи|сделай) )?яркость(?: экрана)?(?: на)? ([0-9]{1,3}) *(?:%|процент(?:а|ов)?)?/
    ),
      let n = Int(m.1), (0...100).contains(n)
    {
      return .brightness(n)
    }
    if text.wholeMatch(
      of:
        /(?:(?:какой|сколько|сколько у меня) )?(?:осталось )?(?:заряд[а]?|батаре[яи])(?: батареи| аккумулятора)?/
    ) != nil {
      return .battery
    }
    switch text {
    case "доложи обстановку", "отчёт", "отчет", "диагностика", "статус", "состояние телефона",
      "статус системы":
      return .report
    case "время", "который час", "сколько времени": return .time
    default: return nil
    }
  }
}

struct DevicePlan: Equatable, Sendable {
  let steps: [DeviceStep]
  init?(_ steps: [DeviceStep]) {
    guard (1...5).contains(steps.count),
      steps.allSatisfy({ step in
        if case .brightness(let n) = step { return (0...100).contains(n) }
        return true
      })
    else { return nil }
    self.steps = steps
  }
  var summary: String {
    steps.enumerated().map { "\($0.offset + 1). \($0.element.label)" }.joined(separator: "\n")
  }
  var needsReview: Bool {
    steps.contains { step in
      switch step {
      case .torch, .brightness: true
      default: false
      }
    }
  }
  @MainActor func run(_ perform: (DeviceStep) -> Outcome) async -> Outcome {
    var replies: [String] = []
    for step in steps {
      await Task.yield()
      if Task.isCancelled { return Outcome(.denied, "Сценарий прерван.") }
      let result = perform(step)
      replies.append(result.message)
      if result.status != .success {
        if replies.count < steps.count { replies.append("Остальные шаги пропущены.") }
        return Outcome(result.status, replies.joined(separator: "\n"))
      }
    }
    return Outcome(.success, replies.joined(separator: "\n"))
  }
}

extension Router {
  static func withoutSalutation(_ line: String) -> String {
    line.replacing(
      /^(?:(?:джарвис|jarvis)[\s.,!:—]+)?(?:пожалуйста[\s,:—]+)?/.ignoresCase(), with: "")
  }
  static func deviceRequest(_ text: String) -> Command? {
    if let prefix = text.prefixMatch(of: /^(?:сценарий|цепочка)\b[\s:,.—]*/) {
      let body = String(text[prefix.range.upperBound...])
      let fragments = body.replacing(/[,;.\s]+(?:а\s+)?(?:затем|потом)[,\s]+/, with: "\n")
        .components(separatedBy: "\n")
      let steps = fragments.compactMap {
        DeviceStep.identify($0.trimmingCharacters(in: .whitespaces))
      }
      guard fragments.count == steps.count, steps.count >= 2, let plan = DevicePlan(steps) else {
        return .clarify(
          "Сценарий не запущен. Укажите от 2 до 5 шагов через «затем». Доступны фонарик, яркость, заряд, время и статус."
        )
      }
      return .device(plan)
    }
    if let step = DeviceStep.identify(text), let plan = DevicePlan([step]) { return .device(plan) }
    if text.contains("яркост") {
      return .clarify("Скажите, например, «Яркость на 60 процентов». Допустимо от 0 до 100.")
    }
    if text.contains("фонар") { return .clarify("Уточните, включить или выключить фонарик.") }
    return nil
  }
}
