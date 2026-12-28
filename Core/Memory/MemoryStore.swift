import Foundation
#if canImport(SQLite3)
  import SQLite3
#else
  import CSQLite
#endif

enum MemoryEdit: Sendable {
  case upsert(Entry), edit(Entry), toggleTask(UUID), removeEntry(UUID), forgetFacts
  case record(Turn), removeTurn(UUID), clearHistory, replace(Memory), clear
}

// All file access, JSON conversion and SQLite calls are isolated from MainActor.
actor MemoryStore {
  private let file: URL
  private let database: URL
  private let backup: URL
  private var connection: Connection?
  private let fm = FileManager.default

  init(file: URL) {
    self.file = file
    database = file.appendingPathExtension("sqlite")
    backup = file.appendingPathExtension("v3-backup")
  }

  func byteCount() -> Int64 {
    (try? fm.attributesOfItem(atPath: database.path)[.size] as? NSNumber)?.int64Value ?? 0
  }

  func trim() { connection = nil }

  func entries(_ query: String = "") throws -> [Entry] {
    try open().entries(query)
  }

  func history(offset: Int = 0, limit: Int = 20) throws -> [Turn] {
    guard offset >= 0, (1...250).contains(limit) else { throw Memory.Failure.invalid }
    return try open().history(offset: offset, limit: limit)
  }

  func snapshot() throws -> Memory { try open().snapshot() }
  func export() throws -> Data { try snapshot().encode() }

  func apply(_ edit: MemoryEdit) throws {
    try open().commit(edit, backup: backup)
  }

  private func read(_ url: URL) throws -> Data {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let bytes = try handle.read(upToCount: Memory.maxBytes + 1) ?? Data()
    guard bytes.count <= Memory.maxBytes else { throw Memory.Failure.invalid }
    return bytes
  }

  private func writeProtected(_ data: Data, to url: URL) throws {
    #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtection])
    #else
      try data.write(to: url, options: .atomic)
    #endif
  }

  // A new database is never exposed until the transaction, integrity check
  // and a full comparison with the validated source have succeeded.
  private func install(_ memory: Memory, replacing: Bool = false) throws {
    let staged = database.appendingPathExtension(UUID().uuidString)
    defer { try? fm.removeItem(at: staged) }
    try writeProtected(Data(), to: staged)
    try Connection.populate(staged, with: memory)
    try Task.checkCancellation()
    if replacing {
      guard !fm.fileExists(atPath: database.path + "-journal") else {
        throw Memory.Failure.invalid
      }
      // Never destroy the only copy of a newer readable database.
      if let current = try? Connection(database).snapshot(), current != memory {
        throw Memory.Failure.invalid
      }
      guard rename(staged.path, database.path) == 0 else { throw Memory.Failure.invalid }
    } else {
      try fm.moveItem(at: staged, to: database)
    }
  }

  // Explicit recovery only. Never silently roll a user back on a lock or I/O error.
  func restoreBackup() throws {
    connection = nil
    let bytes = try read(backup)
    let memory = try Memory.decode(bytes)
    if fm.fileExists(atPath: file.path), try read(file) != bytes { throw Memory.Failure.invalid }
    try install(memory, replacing: fm.fileExists(atPath: database.path))
    if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
  }

  private func open() throws -> Connection {
    if let connection { return connection }
    try Task.checkCancellation()
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    var migrated = false
    if !fm.fileExists(atPath: database.path) {
      if fm.fileExists(atPath: file.path) {
        let bytes = try read(file)
        let memory = try Memory.decode(bytes)
        if !fm.fileExists(atPath: backup.path) { try writeProtected(bytes, to: backup) }
        guard try read(backup) == bytes else { throw Memory.Failure.invalid }
        try install(memory)
        migrated = true
      } else {
        guard !fm.fileExists(atPath: backup.path) else { throw Memory.Failure.invalid }
        try install(Memory())
      }
    }
    let db = try Connection(database)
    guard try db.integer("PRAGMA user_version") == 1 else { throw Memory.Failure.invalid }
    if fm.fileExists(atPath: file.path) {
      // A crash between publishing the database and removing the legacy file
      // is recoverable. A diverging copy requires manual reconciliation.
      guard try read(file) == read(backup) else { throw Memory.Failure.invalid }
      if !migrated, try db.snapshot() != Memory.decode(read(file)) { throw Memory.Failure.invalid }
      try fm.removeItem(at: file)
    }
    connection = db
    return db
  }
}

// Prepared statements own all bound data and are finalized on every exit path.
private final class Statement {
  let ptr: OpaquePointer
  private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  init(_ db: OpaquePointer, _ sql: String) throws {
    var p: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &p, nil) == SQLITE_OK, let p else {
      throw Memory.Failure.invalid
    }
    ptr = p
  }
  deinit { sqlite3_finalize(ptr) }

  func bind(_ n: Int64, at slot: Int32 = 1) throws {
    guard sqlite3_bind_int64(ptr, slot, n) == SQLITE_OK else { throw Memory.Failure.invalid }
  }

  func bind(_ id: UUID, at slot: Int32 = 1) throws {
    guard sqlite3_bind_text(ptr, slot, id.uuidString, -1, Self.transient) == SQLITE_OK
    else { throw Memory.Failure.invalid }
  }

  func bind(_ data: Data, at slot: Int32) throws {
    guard data.count <= Memory.maxBytes,
      data.withUnsafeBytes({ sqlite3_bind_blob(ptr, slot, $0.baseAddress, Int32($0.count), Self.transient) }) == SQLITE_OK
    else { throw Memory.Failure.invalid }
  }

  func next() throws -> Bool {
    switch sqlite3_step(ptr) {
    case SQLITE_ROW: return true
    case SQLITE_DONE: return false
    default: throw Memory.Failure.invalid
    }
  }

  func run() throws {
    guard try !next(), sqlite3_reset(ptr) == SQLITE_OK else { throw Memory.Failure.invalid }
  }

  func item<T: Decodable>(_ type: T.Type) throws -> T {
    guard let p = sqlite3_column_blob(ptr, 0) else { throw Memory.Failure.invalid }
    let bytes = Data(bytes: p, count: Int(sqlite3_column_bytes(ptr, 0)))
    return try JSONDecoder().decode(type, from: bytes)
  }
}

private final class Connection {
  private let db: OpaquePointer

  init(_ url: URL) throws {
    var p: OpaquePointer?
    guard sqlite3_open_v2(url.path, &p, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let p else {
      sqlite3_close(p)
      throw Memory.Failure.invalid
    }
    db = p
    sqlite3_busy_timeout(p, 1500)
    try run("""
      PRAGMA foreign_keys=ON;
      PRAGMA secure_delete=ON;
      PRAGMA temp_store=MEMORY;
      PRAGMA cache_size=-512;
      PRAGMA synchronous=FULL;
      """)
  }
  deinit { sqlite3_close_v2(db) }

  private func run(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Memory.Failure.invalid }
  }

  func integer(_ sql: String, id: UUID? = nil) throws -> Int64 {
    let q = try Statement(db, sql)
    if let id { try q.bind(id) }
    guard try q.next() else { throw Memory.Failure.invalid }
    return sqlite3_column_int64(q.ptr, 0)
  }

  func commit(_ edit: MemoryEdit, backup: URL) throws {
    try transaction {
      try Task.checkCancellation()
      try apply(edit)
      try Task.checkCancellation()
      // No deleted private data may survive in an old JSON backup.
      if FileManager.default.fileExists(atPath: backup.path) {
        try FileManager.default.removeItem(at: backup)
      }
    }
  }

  func transaction(_ work: () throws -> Void) throws {
    try run("BEGIN IMMEDIATE")
    do {
      try work()
      try run("COMMIT")
    } catch {
      try? run("ROLLBACK")
      throw error
    }
  }

  static func populate(_ url: URL, with memory: Memory) throws {
    let db = try Connection(url)
    try db.transaction {
      try db.run("""
        CREATE TABLE entries(seq INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, payload BLOB NOT NULL,
          fact INTEGER NOT NULL);
        CREATE TABLE turns(seq INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE grams(key INTEGER, seq INTEGER REFERENCES entries(seq) ON DELETE CASCADE,
          PRIMARY KEY(key,seq)) WITHOUT ROWID;
        CREATE INDEX by_entry ON grams(seq);
        CREATE TABLE budget(bytes INTEGER NOT NULL);
        INSERT INTO budget VALUES(0);
        PRAGMA user_version=1;
        """)
      for table in ["entries", "turns"] {
        try db.run("""
          CREATE TRIGGER add_\(table) AFTER INSERT ON \(table) BEGIN
            UPDATE budget SET bytes=bytes+length(new.payload)+1; END;
          CREATE TRIGGER change_\(table) AFTER UPDATE ON \(table) BEGIN
            UPDATE budget SET bytes=bytes+length(new.payload)-length(old.payload); END;
          CREATE TRIGGER delete_\(table) AFTER DELETE ON \(table) BEGIN
            UPDATE budget SET bytes=bytes-length(old.payload)-1; END;
          """)
      }
      try db.insertAll(memory)
    }
    guard try db.integer("SELECT count(*) FROM pragma_quick_check WHERE quick_check != 'ok'") == 0,
          try db.snapshot() == memory else { throw Memory.Failure.invalid }
  }

  private func insertAll(_ memory: Memory) throws {
    for entry in memory.entries.reversed() {
      try Task.checkCancellation()
      try put(entry, existing: false)
    }
    for turn in memory.turns.reversed() { try insert(turn) }
  }

  // Candidate selection uses a B-tree of UTF-8 trigrams, independent of FTS
  // extensions. Always apply the old localized predicate as a final filter.
  private static func folded(_ s: String) -> String.UTF8View {
    s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru_RU"))
      .precomposedStringWithCanonicalMapping.utf8
  }

  private func put(_ entry: Entry, existing: Bool) throws {
    let sql = existing
      ? "UPDATE entries SET payload=?2, fact=?3 WHERE id=?1"
      : "INSERT INTO entries(id,payload,fact) VALUES(?1,?2,?3)"
    let q = try Statement(db, sql)
    try q.bind(entry.id)
    try q.bind(JSONEncoder().encode(entry), at: 2)
    try q.bind(entry.fact == true ? 1 : 0, at: 3)
    try q.run()
    let seq = try integer("SELECT seq FROM entries WHERE id=?", id: entry.id)
    if existing {
      let remove = try Statement(db, "DELETE FROM grams WHERE seq=?")
      try remove.bind(seq)
      try remove.run()
    }
    let insert = try Statement(db, "INSERT INTO grams VALUES(?,?)")
    try insert.bind(seq, at: 2)
    var seen = Set<Int64>()
    var key: Int64 = 0
    let bytes = Self.folded(entry.text)
    // An unusually large grapheme sequence should not explode the index.
    if bytes.count > 4096 {
      try insert.bind(-1)
      try insert.run()
      return
    }
    for (i, byte) in bytes.enumerated() {
      key = ((key << 8) | Int64(byte)) & 0xFFFFFF
      if i >= 2 && seen.insert(key).inserted {
        try insert.bind(key)
        try insert.run()
      }
    }
  }

  private func insert(_ turn: Turn) throws {
    let q = try Statement(db, "INSERT INTO turns(id,payload) VALUES(?,?)")
    try q.bind(turn.id)
    try q.bind(JSONEncoder().encode(turn), at: 2)
    try q.run()
  }

  func entries(_ query: String) throws -> [Entry] {
    let prefix = Self.folded(query).prefix(3)
    let q: Statement
    if prefix.count == 3 {
      q = try Statement(db, """
        SELECT payload FROM entries WHERE seq IN (SELECT seq FROM grams WHERE key IN (?, -1))
        ORDER BY seq DESC
        """)
      try q.bind(prefix.reduce(0) { ($0 << 8) | Int64($1) })
    } else {
      q = try Statement(db, "SELECT payload FROM entries ORDER BY seq DESC")
    }
    var rows: [Entry] = []
    while try q.next() {
      try Task.checkCancellation()
      let row = try q.item(Entry.self)
      if query.isEmpty || row.text.localizedCaseInsensitiveContains(query) { rows.append(row) }
    }
    return rows
  }

  func history(offset: Int, limit: Int) throws -> [Turn] {
    let q = try Statement(db, "SELECT payload FROM turns ORDER BY seq DESC LIMIT ? OFFSET ?")
    try q.bind(Int64(limit))
    try q.bind(Int64(offset), at: 2)
    var rows: [Turn] = []
    while try q.next() { rows.append(try q.item(Turn.self)) }
    return rows
  }

  func snapshot() throws -> Memory {
    try Memory(entries: entries(""), turns: history(offset: 0, limit: 250))
  }

  private func remove(_ table: String, id: UUID) throws {
    let q = try Statement(db, "DELETE FROM \(table) WHERE id=?")
    try q.bind(id)
    try q.run()
  }

  func apply(_ edit: MemoryEdit) throws {
    switch edit {
    case .upsert(let entry), .edit(let entry):
      guard Router.safe(entry.text), !(entry.task && entry.fact == true)
      else { throw Memory.Failure.invalid }
      let exists = try integer("SELECT count(*) FROM entries WHERE id=?", id: entry.id) == 1
      if case .edit = edit, !exists { throw Memory.Failure.invalid }
      if !exists, try integer("SELECT count(*) FROM entries") >= 2000 { throw Memory.Failure.invalid }
      try put(entry, existing: exists)
    case .toggleTask(let id):
      let q = try Statement(db, "SELECT payload FROM entries WHERE id=?")
      try q.bind(id)
      guard try q.next() else { throw Memory.Failure.invalid }
      var entry = try q.item(Entry.self)
      guard entry.task else { throw Memory.Failure.invalid }
      entry.done.toggle()
      let change = try Statement(db, "UPDATE entries SET payload=? WHERE id=?")
      try change.bind(JSONEncoder().encode(entry), at: 1)
      try change.bind(id, at: 2)
      try change.run()
    case .removeEntry(let id): try remove("entries", id: id)
    case .forgetFacts: try run("DELETE FROM entries WHERE fact=1")
    case .record(let turn):
      guard turn.question.count <= 1500, turn.reply.count <= 4000,
            !Router.looksSensitive(turn.question), !Router.looksSensitive(turn.reply)
      else { throw Memory.Failure.invalid }
      try insert(turn)
      try run("DELETE FROM turns WHERE seq <= (SELECT seq FROM turns ORDER BY seq DESC LIMIT 1 OFFSET 250)")
    case .removeTurn(let id): try remove("turns", id: id)
    case .clearHistory: try run("DELETE FROM turns")
    case .clear: try run("DELETE FROM turns; DELETE FROM entries")
    case .replace(let memory):
      _ = try memory.encode()
      try run("DELETE FROM turns; DELETE FROM entries")
      try insertAll(memory)
      guard try snapshot() == memory else { throw Memory.Failure.invalid }
    }
    // Preserve the v3 backup size limit without serializing all rows on every write.
    let bytes = try integer("""
      SELECT bytes - EXISTS(SELECT 1 FROM entries) - EXISTS(SELECT 1 FROM turns) FROM budget
      """)
    let overhead = #"{"version":1,"entries":[],"turns":[]}"#.utf8.count
    guard bytes + Int64(overhead) <= Memory.maxBytes else { throw Memory.Failure.invalid }
  }
}
