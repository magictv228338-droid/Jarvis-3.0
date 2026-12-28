import Foundation

struct Entry: Codable, Identifiable, Equatable, Sendable {
  var id = UUID()
  var created = Date()
  var text: String
  var task = false
  var done = false
  var fact: Bool? = nil  // Missing in backups created before JarvisLink migration.
}
struct Turn: Codable, Identifiable, Equatable, Sendable {
  var id = UUID()
  var created = Date()
  var question: String
  var reply: String
}
struct Memory: Codable, Equatable, Sendable {
  var version = 1
  var entries: [Entry] = []
  var turns: [Turn] = []
  enum Failure: Error { case invalid }
  static let maxBytes = 4_000_000
  static func decode(_ data: Data) throws -> Self {
    guard data.count <= maxBytes else { throw Failure.invalid }
    let m = try JSONDecoder().decode(Self.self, from: data)
    guard m.version == 1, m.entries.count <= 2000, m.turns.count <= 250,
      Set(m.entries.map(\.id)).count == m.entries.count,
      Set(m.turns.map(\.id)).count == m.turns.count,
      m.entries.allSatisfy({ Router.safe($0.text) && !($0.task && $0.fact == true) }),
      m.turns.allSatisfy({
        $0.question.count <= 1500 && $0.reply.count <= 4000 && !Router.looksSensitive($0.question)
          && !Router.looksSensitive($0.reply)
      })
    else { throw Failure.invalid }
    return m
  }
  func encode() throws -> Data {
    let data = try JSONEncoder().encode(self)
    _ = try Self.decode(data)
    return data
  }
  func write(to url: URL) throws {
    #if os(iOS)
      try encode().write(to: url, options: [.atomic, .completeFileProtection])
    #else
      try encode().write(to: url, options: .atomic)
    #endif
  }
  mutating func record(_ q: String, _ a: String) {
    guard !Router.looksSensitive(q), !Router.looksSensitive(a) else { return }
    turns.insert(Turn(question: String(q.prefix(1500)), reply: String(a.prefix(4000))), at: 0)
    turns = Array(turns.prefix(250))
  }
  var facts: [Entry] { entries.filter { $0.fact == true } }
  func search(_ query: String) -> [Entry] {
    entries.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }
  }
}

struct Ticket: Identifiable, Sendable {
  let id: UUID
  let command: Command
  init(_ command: Command, id: UUID = UUID()) {
    self.command = command
    self.id = id
  }
}

// Consume before suspension. One presentation can lead to at most one API call.
struct Gate {
  private(set) var current: Ticket?
  private var consumed = Set<UUID>()
  mutating func present(_ ticket: Ticket) {
    if current == nil && !consumed.contains(ticket.id) { current = ticket }
  }
  mutating func resolve(_ id: UUID, allow: Bool) -> Command? {
    guard let t = current, t.id == id, consumed.insert(id).inserted else { return nil }
    current = nil
    return allow ? t.command : nil
  }
}
