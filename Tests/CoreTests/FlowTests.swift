import XCTest

@testable import JarvisCore

private actor Counter {
  var n = 0
  func hit() { n += 1 }
}
final class FlowTests: XCTestCase {
  func testGate() {
    var g = Gate()
    let t = Ticket(.reminder("Урок", Date()))
    g.present(t)
    XCTAssertNil(g.resolve(UUID(), allow: true))
    XCTAssertEqual(g.resolve(t.id, allow: true), t.command)
    g.present(t)
    XCTAssertNil(g.resolve(t.id, allow: true))
    let other = Ticket(.note("Отказ"))
    g.present(other)
    XCTAssertNil(g.resolve(other.id, allow: false))
    XCTAssertNil(g.resolve(other.id, allow: true))
  }
  func testMemory() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    var m = Memory()
    m.entries.append(Entry(text: "Урок"))
    for _ in 0...260 { m.record("Вопрос", "Ответ") }
    try m.write(to: url)
    let data = try Data(contentsOf: url)
    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("key"))
    let copy = try Memory.decode(data)
    XCTAssertEqual(copy, m)
    XCTAssertEqual(copy.turns.count, 250)
    XCTAssertEqual(copy.search("урок").count, 1)
    XCTAssertThrowsError(try Memory.decode(Data()))
    m.entries.append(m.entries[0])
    XCTAssertThrowsError(try m.encode())
  }
  func testCalls() throws {
    func parse(_ name: String, _ args: String) throws -> Command {
      try GroqCall(id: "call_1", name: name, arguments: args).command
    }
    XCTAssertEqual(try parse("timer", #"{"seconds":300}"#), .timer(300))
    for args in [
      #"{"seconds":true}"#, #"{"seconds":0}"#, #"{"seconds":1,"extra":2}"#, #"{"seconds":1.5}"#,
    ] {
      XCTAssertThrowsError(try parse("timer", args))
    }
    XCTAssertThrowsError(try parse("shell", "{}"))
  }
  @MainActor func testStatuses() async {
    for (code, issue) in [
      (401, ServiceError.key), (403, .denied), (429, .quota), (503, .busy), (0, .offline),
    ] {
      let count = Counter()
      let provider = GroqProvider { request in
        XCTAssertNil(request.url?.query)
        await count.hit()
        if code == 0 { throw URLError(.notConnectedToInternet) }
        throw ServiceError(code)
      }
      do {
        _ = try await provider.answer(
          .question("Вопрос", context: []), key: GroqConfig.keyPrefix + UUID().uuidString,
          short: true, update: { _ in })
        XCTFail()
      } catch { XCTAssertEqual(error as? ServiceError, issue) }
      let n = await count.n
      XCTAssertEqual(n, code == 503 || code == 0 ? 2 : 1)
    }
  }

  func testSensitiveDataGuard() {
    let marker = "Authorization: Bearer"
    var memory = Memory()
    memory.record(marker, "данные")
    XCTAssertTrue(memory.turns.isEmpty)
    XCTAssertFalse(Router.safe(marker))
  }
  @MainActor func testCancellation() async throws {
    let count = Counter()
    let provider = GroqProvider { _ in
      await count.hit()
      try await Task.sleep(for: .seconds(5))
      throw ServiceError.busy
    }
    let job = Task {
      try await provider.answer(
        .question("Вопрос", context: []), key: GroqConfig.keyPrefix + UUID().uuidString,
        short: true, update: { _ in })
    }
    for _ in 0..<100 {
      if await count.n == 1 { break }
      try await Task.sleep(for: .milliseconds(5))
    }
    job.cancel()
    do {
      _ = try await job.value
      XCTFail()
    } catch is CancellationError {}
    let n = await count.n
    XCTAssertEqual(n, 1)
  }
}
