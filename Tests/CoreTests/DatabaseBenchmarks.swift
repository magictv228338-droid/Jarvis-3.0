import Foundation
import XCTest

@testable import JarvisCore

final class DatabaseBenchmarks: XCTestCase, @unchecked Sendable {
  func testLargeDatabaseForReleaseComparison() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("memory-1.json")
    let date = Date(timeIntervalSinceReferenceDate: 820_000_000)
    let memory = Memory(
      entries: (0..<1800).map {
        Entry(created: date, text: "Запись \($0) текст для поиска строк", task: $0 % 2 == 0)
      },
      turns: (0..<250).map {
        Turn(created: date, question: "Вопрос \($0)", reply: String(repeating: "Ответ ", count: 40))
      })
    try memory.write(to: file)
    let measure = ProcessInfo.processInfo.environment["JARVIS_DB_BENCH"] == "1"
    func bench(_ title: String, _ block: () async throws -> Int) async throws {
      var times: [Double] = []
      for i in 0...10 {
        let start = ProcessInfo.processInfo.systemUptime
        let n = try await block()
        let dt = ProcessInfo.processInfo.systemUptime - start
        XCTAssertGreaterThan(n, 0)
        if i > 0 { times.append(dt * 1000) }
      }
      let t = times.sorted()
      print(title, "median ms", (t[4] + t[5]) / 2)
    }
    if measure {
      print("JSON bytes", try Data(contentsOf: file).count)
      let legacy = dir.appendingPathComponent("legacy.json")
      try memory.write(to: legacy)
      var old = memory
      try await bench("JSON page") { try Memory.decode(Data(contentsOf: legacy)).turns.prefix(20).count }
      try await bench("JSON write") {
        old.record("Вопрос", "Ответ")
        try old.write(to: legacy)
        return 1
      }
      try await bench("RAM search") { old.search("1799").count }
    }
    let db = MemoryStore(file: file)
    let start = ProcessInfo.processInfo.systemUptime
    let loaded = try await db.history()
    let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
    XCTAssertEqual(loaded, Array(memory.turns.prefix(20)))
    let match = try await db.entries("1799")
    XCTAssertEqual(match, memory.search("1799"))
    if measure {
      print("SQLite first page with migration, ms", elapsed)
      try await bench("SQLite page") { try await db.history().count }
      try await bench("SQLite write") {
        try await db.apply(.record(Turn(question: "Вопрос", reply: "Ответ")))
        return 1
      }
      try await bench("SQLite search") { try await db.entries("1799").count }
      print("SQLite bytes", await db.byteCount())
    }
    let last = Turn(question: "Тест", reply: "Ответ")
    try await db.apply(.record(last))
    let copy = try await db.export()
    let decoded = try Memory.decode(copy)
    XCTAssertEqual(decoded.entries, memory.entries)
    XCTAssertEqual(decoded.turns.count, 250)
    XCTAssertEqual(decoded.turns.first, last)
  }
}
