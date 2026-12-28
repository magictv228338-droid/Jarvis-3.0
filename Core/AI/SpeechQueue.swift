import Foundation

// Feed only the new suffix of cumulative text updates into the local synthesizer.
struct SpeechQueue {
  private var received = ""
  private var remainder = ""
  static let limit = 8
  var pendingCount: Int { pending.count }
  private var pending: [String] = []
  mutating func discard(through text: String? = nil) {
    if let text { received = text }
    remainder = ""
    pending.removeAll()
  }
  mutating func append(_ text: String, final: Bool) {
    guard text.utf8.starts(with: received.utf8) else { return }
    remainder += String(decoding: text.utf8.dropFirst(received.utf8.count), as: UTF8.self)
    received = text
    while let end = remainder.firstMatch(of: /[.!?…]+\s+|\n+/)?.range.upperBound {
      push(String(remainder[..<end]))
      remainder = String(remainder[end...])
    }
    if final {
      push(remainder)
      remainder = ""
    }
  }
  private mutating func push(_ s: String) {
    let line = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !line.isEmpty else { return }
    // Preserve all speech within the decoder's 24 KB text ceiling.
    if pending.count < Self.limit { pending.append(line) }
    else { pending[Self.limit - 1] += " " + line }
  }
  mutating func take() -> String? {
    guard !pending.isEmpty else { return nil }
    return pending.removeFirst()
  }
}

// This detector can only interrupt playback. No words here enter the command router.
struct PlaybackCue {
  private let spoken: Set<String>
  init(saying text: String) { spoken = Set(Self.words(text)) }

  private static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map {
      $0 == "jarvis" ? "джарвис" : String($0)
    }
  }
  func accepts(_ recognition: String) -> Bool {
    let words = Self.words(recognition)
    let cue = words == ["стоп"] || words == ["джарвис"] || words == ["джарвис", "стоп"]
    return cue && words.contains { !spoken.contains($0) }
  }
}
