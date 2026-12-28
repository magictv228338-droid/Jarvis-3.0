import Foundation

// Only UI samples are droppable. The tap sends every PCM buffer to Speech first.
// One gate per command, shared by the audio callback and the main queue.
final class SpeechLevelGate: @unchecked Sendable {
  private let lock = NSLock()
  private var interval: UInt64 = 0
  private var next: UInt64 = 0
  private var pending = false

  func setRate(_ frames: Int) {
    lock.lock()
    defer { lock.unlock() }
    let rate = UInt64(max(0, min(frames, 15)))
    interval = rate == 0 ? 0 : (1_000_000_000 + rate - 1) / rate
  }

  func reserve(at now: UInt64) -> Bool {
    // Never block the audio thread on a setting change or a slow main queue.
    guard lock.try() else { return false }
    defer { lock.unlock() }
    guard interval > 0, !pending, now >= next else { return false }
    next = now &+ interval
    pending = true
    return true
  }

  func finish() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    defer { pending = false }
    return pending && interval > 0
  }
}
