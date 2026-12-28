import AlarmKit
import EventKit
import SwiftUI
import UIKit

private struct Signal: AlarmMetadata {}

@MainActor final class Phone {
  private lazy var store = EKEventStore()
  private lazy var manager = AlarmManager.shared
  private let timerKey = "jarvis.timerIDs"
  private var timerIDs: [String] {
    get { UserDefaults.standard.stringArray(forKey: timerKey) ?? [] }
    set { UserDefaults.standard.set(newValue, forKey: timerKey) }
  }
  private let denied = Outcome(.denied, "Нет разрешения. Проверьте доступ в настройках iOS.")
  private let failed = Outcome(
    .error, "Не удалось подтвердить результат. Проверьте данные на устройстве.")
  private let missing = Outcome(
    .unsupported, "Нет доступного списка или календаря. Настройте его в iOS.")

  // System intents can use previously granted access only. Never open
  // Settings, request a new permission, or follow a URL from this path.
  func executeAuthorized(_ command: Command) async -> Outcome {
    let allowed: Bool
    switch command {
    case .alarm, .timer, .cancelTimer: allowed = manager.authorizationState == .authorized
    case .event:
      let status = EKEventStore.authorizationStatus(for: .event)
      allowed = status == .fullAccess || status == .writeOnly
    case .reminder, .undatedReminder:
      allowed = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    default: return Outcome(.unsupported, QuickCommand.manual)
    }
    guard allowed, !Task.isCancelled else { return denied }
    return await execute(command, mayRequestAccess: false)
  }

  func execute(_ command: Command, mayRequestAccess: Bool = true) async -> Outcome {
    do {
      switch command {
      case .device(let plan): return await plan.run { Device.perform($0) }
      case .external(let link):
        guard let url = link.url else { return Outcome(.denied, "Недопустимый адрес.") }
        let ok = await UIApplication.shared.open(url)
        return ok ? Outcome(.success, "Ссылка передана системе.") : failed
      case .twitch:
        let ok = await UIApplication.shared.open(URL(string: "https://www.twitch.tv/")!)
        return ok ? Outcome(.success, "Ссылка передана системе.") : failed
      case .event, .events:
        let reading = command == .events
        if reading {
          guard try await store.requestFullAccessToEvents() else { return denied }
        } else if EKEventStore.authorizationStatus(for: .event) != .fullAccess
          && EKEventStore.authorizationStatus(for: .event) != .writeOnly
        {
          guard mayRequestAccess, try await store.requestWriteOnlyAccessToEvents() else {
            return denied
          }
        }
        try Task.checkCancellation()
        if case .event(let title, let start, let minutes) = command {
          guard start > Date(), Router.safe(title), (1...1440).contains(minutes) else {
            return failed
          }
          guard let calendar = store.defaultCalendarForNewEvents else { return missing }
          let e = EKEvent(eventStore: store)
          e.calendar = calendar
          e.title = title
          e.startDate = start
          e.endDate = start.addingTimeInterval(Double(minutes) * 60)
          try store.save(e, span: .thisEvent)
          return Outcome(.success, "Событие сохранено на \(start.local).")
        }
        let now = Date()
        let p = store.predicateForEvents(
          withStart: now, end: Calendar.current.date(byAdding: .day, value: 7, to: now)!,
          calendars: nil)
        let events = store.events(matching: p).sorted { $0.startDate < $1.startDate }
        return Outcome(
          .success,
          events.isEmpty
            ? "На ближайшую неделю событий нет."
            : events.prefix(5).map { $0.startDate.local + " • " + ($0.title ?? "Событие") }.joined(
              separator: "\n"))
      case .reminder, .reminders, .undatedReminder:
        if EKEventStore.authorizationStatus(for: .reminder) != .fullAccess {
          guard mayRequestAccess, try await store.requestFullAccessToReminders() else {
            return denied
          }
        }
        try Task.checkCancellation()
        if case .undatedReminder(let title) = command {
          guard Router.safe(title) else { return failed }
          guard let calendar = store.defaultCalendarForNewReminders() else { return missing }
          let item = EKReminder(eventStore: store)
          item.calendar = calendar
          item.title = title
          try store.save(item, commit: true)
          return Outcome(.success, "Напоминание сохранено без даты и сигнала.")
        }
        if case .reminder(let title, let date) = command {
          guard Router.safe(title), date > Date() else { return failed }
          guard let calendar = store.defaultCalendarForNewReminders() else { return missing }
          let item = EKReminder(eventStore: store)
          item.calendar = calendar
          item.title = title
          let schedule = ReminderSchedule.components(for: date)
          item.startDateComponents = schedule
          item.dueDateComponents = schedule
          item.addAlarm(EKAlarm(absoluteDate: date))
          try store.save(item, commit: true)
          return Outcome(.success, "Напоминание сохранено на \(date.local).")
        }
        let predicate = store.predicateForIncompleteReminders(
          withDueDateStarting: Date(),
          ending: Calendar.current.date(byAdding: .day, value: 30, to: Date()), calendars: nil)
        let lines: [String]? = await withCheckedContinuation { continuation in
          store.fetchReminders(matching: predicate) { @Sendable values in
            let gregorian = Calendar(identifier: .gregorian)
            let items = values?.compactMap { item -> (Date, String)? in
              guard let c = item.dueDateComponents, let date = gregorian.date(from: c) else {
                return nil
              }
              return (date, item.title ?? "Напоминание")
            }.sorted { $0.0 < $1.0 }.prefix(5).map { $0.0.local + " • " + $0.1 }
            continuation.resume(returning: items)
          }
        }
        guard let lines else { return failed }
        return Outcome(
          .success, lines.isEmpty ? "На 30 дней напоминаний нет." : lines.joined(separator: "\n"))
      case .timer, .alarm, .alarms, .cancelTimer:
        if manager.authorizationState != .authorized {
          guard mayRequestAccess, try await manager.requestAuthorization() == .authorized else {
            return denied
          }
        }
        try Task.checkCancellation()
        let list = try manager.alarms
        let current = Set(list.map { $0.id.uuidString })
        timerIDs = timerIDs.filter(current.contains)
        if command == .cancelTimer {
          guard let id = timerIDs.last.flatMap(UUID.init(uuidString:)) else {
            return Outcome(.unsupported, "Активного таймера Jarvis нет.")
          }
          if list.contains(where: { $0.id == id && $0.state == .alerting }) {
            try manager.stop(id: id)
          } else {
            try manager.cancel(id: id)
          }
          timerIDs.removeLast()
          return Outcome(.success, "Таймер отменён.")
        }
        if command == .alarms {
          let labels = list.map { item -> String in
            let kind = timerIDs.contains(item.id.uuidString) ? "Таймер" : "Будильник"
            let state: String
            switch item.state {
            case .alerting: state = "звонит"
            case .paused: state = "пауза"
            case .countdown: state = "идёт отсчёт"
            case .scheduled: state = "запланирован"
            @unknown default: state = "неизвестно"
            }
            if case .fixed(let date) = item.schedule { return "\(kind) • \(date.local) • \(state)" }
            return kind + " • " + state
          }
          return Outcome(
            .success, labels.isEmpty ? "Сигналов Jarvis нет." : labels.joined(separator: "\n"))
        }
        let fire: Date
        let timer: Bool
        switch command {
        case .timer(let seconds) where (1...86400).contains(seconds):
          fire = Date().addingTimeInterval(Double(seconds))
          timer = true
        case .alarm(let date) where date > Date():
          fire = date
          timer = false
        default: return failed
        }
        let title: LocalizedStringResource = timer ? "Таймер Jarvis" : "Будильник Jarvis"
        let stop = AlarmButton(text: "Стоп", textColor: .white, systemImageName: "stop.fill")
        let alert = AlarmPresentation.Alert(title: title, stopButton: stop)
        let attrs = AlarmAttributes(
          presentation: AlarmPresentation(alert: alert), metadata: Signal(), tintColor: .cyan)
        let config = AlarmManager.AlarmConfiguration<Signal>.alarm(
          schedule: .fixed(fire), attributes: attrs)
        let scheduled = try await manager.schedule(id: UUID(), configuration: config)
        if timer { timerIDs.append(scheduled.id.uuidString) }
        return Outcome(.success, "Сигнал Jarvis запланирован на \(fire.local).")
      default: return Outcome(.unsupported, "Действие недоступно.")
      }
    } catch { return failed }
  }
}
