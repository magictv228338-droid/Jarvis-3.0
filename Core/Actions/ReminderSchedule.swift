import Foundation

// EventKit requires Gregorian components for iOS reminders with a due date.
// Use the same values for start and due, keeping the local time zone explicit.
enum ReminderSchedule {
  static func components(for date: Date, zone: TimeZone = .current) -> DateComponents {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar.dateComponents(
      [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date)
  }
}
