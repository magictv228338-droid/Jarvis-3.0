import Foundation

// Only an authenticated App Intent can enqueue a voice request.
// A URL may only switch the visible tab, never supply text or request audio.
struct LaunchQueue: Equatable {
  enum Destination: Equatable { case open, voice }
  private var pending: Destination?
  private var created: TimeInterval = 0
  private(set) var change = UUID()

  mutating func request(
    _ target: Destination, at now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) {
    pending = target
    created = now
    change = UUID()
  }
  mutating func cancel() { pending = nil }
  mutating func consume(active: Bool, at now: TimeInterval = ProcessInfo.processInfo.systemUptime)
    -> Destination?
  {
    guard active, let target = pending else { return nil }
    pending = nil
    if target == .voice && !(0...8).contains(now - created) { return .open }
    return target
  }
  mutating func handle(_ url: URL) {
    guard url.absoluteString == "jarvis3://open" else { return }
    request(.open)
  }
}
