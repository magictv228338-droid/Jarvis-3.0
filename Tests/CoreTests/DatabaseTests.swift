import Foundation
import XCTest

@testable import JarvisCore

final class DatabaseTests: XCTestCase, @unchecked Sendable {
  private func testFile() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    addTeardownBlock { try FileManager.default.removeItem(at: dir) }
    return dir.appendingPathComponent("memory-1.json")
  }

  func testLazyMigrationFullRoundTripAndExplicitRecovery() async throws {
    let file = try testFile()
    let db = MemoryStore(file: file)
    let original = Memory(
      entries: [Entry(text: "Дело", task: true, done: true), Entry(text: "Заметка"),
                Entry(text: "Факт", fact: true)],
      turns: [Turn(question: "Вопрос", reply: "Ответ")])
    try original.write(to: file)
    let bytes = try Data(contentsOf: file)
    let size = await db.byteCount()
    XCTAssertEqual(size, 0)
    let result = try await db.snapshot()
    XCTAssertEqual(result, original)
    let backup = file.appendingPathExtension("v3-backup")
    XCTAssertEqual(try Data(contentsOf: backup), bytes)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    await db.trim()
    let sqlite = file.appendingPathExtension("sqlite")
    try Data("damaged".utf8).write(to: sqlite)
    do { _ = try await db.history(); XCTFail("Must fail closed") } catch {}
    try await db.restoreBackup()
    let export = try await db.export()
    XCTAssertEqual(try Memory.decode(export), original)
    try await db.apply(.forgetFacts)
    XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
    do { try await db.restoreBackup(); XCTFail("Deleted facts must stay deleted") } catch {}
    let remaining = try await db.snapshot()
    XCTAssertEqual(remaining.entries, Array(original.entries.prefix(2)))
    XCTAssertEqual(remaining.turns, original.turns)
  }

  func testInvalidLegacyNeverOverwrittenOrSilentlyReset() async throws {
    let file = try testFile()
    let original = Data("{".utf8)
    try original.write(to: file)
    let db = MemoryStore(file: file)
    do { try await db.apply(.upsert(Entry(text: "Дело"))); XCTFail("Invalid JSON") } catch {}
    XCTAssertEqual(try Data(contentsOf: file), original)
    let size = await db.byteCount()
    XCTAssertEqual(size, 0)
  }

  func testCrashRecoveryRejectsDivergingSourceAndStaleRecovery() async throws {
    let file = try testFile()
    let db = MemoryStore(file: file)
    let original = Memory(entries: [Entry(text: "До")])
    try original.write(to: file)
    let bytes = try Data(contentsOf: file)
    _ = try await db.entries()
    await db.trim()
    try bytes.write(to: file)
    let afterCrash = try await db.entries()
    XCTAssertEqual(afterCrash, original.entries)
    await db.trim()
    try Memory(entries: [Entry(text: "После")]).write(to: file)
    do { _ = try await db.entries(); XCTFail("Diverging copy") } catch {}
    do { try await db.restoreBackup(); XCTFail("Do not clobber") } catch {}
    XCTAssertEqual(try Memory.decode(Data(contentsOf: file)).entries.first?.text, "После")
  }

  func testPagingRetentionAndHistoryErasure() async throws {
    let file = try testFile()
    let db = MemoryStore(file: file)
    let all = (0..<250).map { Turn(question: String($0), reply: "Ответ №\($0)") }
    let note = Entry(text: "Заметка")
    try await db.apply(.replace(Memory(entries: [note], turns: all)))
    let first = try await db.history()
    XCTAssertEqual(first, Array(all.prefix(20)))
    var pages: [Turn] = []
    for offset in stride(from: 0, to: 270, by: 20) {
      pages += try await db.history(offset: offset)
    }
    XCTAssertEqual(pages, all)
    let latest = Turn(question: "Новая", reply: "Ответ")
    try await db.apply(.record(latest))
    let state = try await db.snapshot()
    XCTAssertEqual(state.turns, [latest] + all.dropLast())
    try await db.apply(.removeTurn(latest.id))
    let page = try await db.history(limit: 1)
    XCTAssertEqual(page, [all[0]])
    try await db.apply(.clearHistory)
    let empty = try await db.snapshot()
    XCTAssertEqual(empty, Memory(entries: [note]))
    do { _ = try await db.history(offset: -1); XCTFail() } catch {}
  }

  func testIndexedSearchMatchesLegacyAndTracksEdits() async throws {
    let file = try testFile()
    let db = MemoryStore(file: file)
    var entry = Entry(text: "Купить молоко", task: true)
    var source = Memory(entries: [entry, Entry(text: "Ёлка"), Entry(text: "Дом 12")])
    try await db.apply(.replace(source))
    for query in ["", "КУПИТЬ", "мОл", "око", "ё", "ёлк", "1", "12", "%_", "дОМ 12", "🇷🇺"] {
      let found = try await db.entries(query)
      XCTAssertEqual(found, source.search(query))
    }
    try await db.apply(.toggleTask(entry.id))
    entry.done = true
    let toggled = try await db.entries("молоко")
    XCTAssertEqual(toggled, [entry])
    entry.text = "Прочитать книгу"
    try await db.apply(.edit(entry))
    source.entries[0] = entry
    let changed = try await db.snapshot()
    XCTAssertEqual(changed, source)
    let removed = try await db.entries("молоко")
    XCTAssertTrue(removed.isEmpty)
    let found = try await db.entries("книгу")
    XCTAssertEqual(found, [entry])
    try await db.apply(.removeEntry(entry.id))
    do { try await db.apply(.edit(entry)); XCTFail("Must not resurrect") } catch {}
    do { try await db.apply(.toggleTask(entry.id)); XCTFail("Must not resurrect") } catch {}
  }

  func testAtomicRollbackAndPrivacy() async throws {
    let db = MemoryStore(file: try testFile())
    let entry = Entry(text: "Дело")
    try await db.apply(.upsert(entry))
    let invalid = Memory(entries: [entry, entry])
    do { try await db.apply(.replace(invalid)); XCTFail("Duplicate ID") } catch {}
    let turn = Turn(question: "authorization: bearer тест", reply: "Недопустимо")
    do { try await db.apply(.record(turn)); XCTFail("Sensitive data") } catch {}
    let preserved = try await db.snapshot()
    XCTAssertEqual(preserved, Memory(entries: [entry]))
    try await db.apply(.clear)
    await db.trim()
    let cleared = try await db.snapshot()
    XCTAssertEqual(cleared, Memory())
  }
}
