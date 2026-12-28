import XCTest
@testable import JarvisCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class PerformanceTests: XCTestCase {
  func testAdaptiveLimitsRestoreAndDefaults() throws {
    let suite = UUID().uuidString
    let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    XCTAssertEqual(PerformanceMode.saved(in: prefs), .automatic)
    var state = DeviceConditions()
    func policy(_ mode: PerformanceMode = .automatic) -> PerformancePolicy {
      PerformancePolicy(mode, state, ecoInterruption: false)
    }
    for (mode, fps) in zip(PerformanceMode.allCases, [24,12,24,30]) {
      prefs.set(mode.rawValue, forKey: PerformanceMode.storageKey)
      XCTAssertEqual(PerformanceMode.saved(in: prefs), mode)
      XCTAssertEqual(policy(mode).fps, fps)
    }
    XCTAssertFalse(policy(.eco).interruption)
    XCTAssertTrue(policy().interruption)
    state.battery = 0.2
    XCTAssertEqual(policy().fps, 24)
    state.battery = 0.19
    XCTAssertEqual(policy(.maximum).fps, 12)
    state.battery = nil
    state.lowPower = true
    XCTAssertEqual(policy().mode, .eco)
    state.lowPower = false
    state.heat = .fair
    XCTAssertEqual(policy().fps, 12)
    state.heat = .serious
    XCTAssertFalse(policy().animate)
    state.heat = .critical
    XCTAssertFalse(policy(.maximum).interruption)
    state.heat = .nominal
    state.active = false
    XCTAssertEqual(policy().fps, 0)
    state.active = true
    XCTAssertEqual(policy().fps, 24)
    XCTAssertEqual(policy(.maximum).fps, 30)
  }

  func testBoundedSpeechPreservesAllSentences() {
    var queue = SpeechQueue()
    let items = (0..<500).map { String($0) + "." }
    let text = items.joined(separator: " ")
    queue.append(text, final: true)
    XCTAssertLessThanOrEqual(queue.pendingCount, SpeechQueue.limit)
    var output: [String] = []
    while let line = queue.take() { output.append(line) }
    XCTAssertEqual(output.joined(separator: " "), text)
  }

  @MainActor func testBurstDeliversFirstAndLastWithFewerUpdates() async throws {
    let packet = try SSEFixture.packet(content: "а")
    let last = try SSEFixture.packet(content: "!", finish: "stop") + SSEFixture.done
    let p = GroqProvider { _ in
      GroqConnection(AsyncThrowingStream { c in
        for _ in 0..<100 { c.yield(packet) }
        c.yield(last)
        c.finish()
      })
    }
    var seen: [String] = []
    let result = try await p.answer(.question("Тест", context: []),
      key: GroqConfig.keyPrefix + UUID().uuidString, short: true) { seen.append($0) }
    XCTAssertEqual(seen.first, "а")
    XCTAssertEqual(seen.last, String(repeating: "а", count: 100) + "!")
    XCTAssertEqual(result, .text(try XCTUnwrap(seen.last)))
    XCTAssertLessThan(seen.count, 101)
  }

  func testCancellationReachesSuspendedURLTask() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SuspendedRequest.self]
    let stream = GroqConnection.connect(URLRequest(url: URL(string: "https://stub.invalid")!),
      configuration: config)
    defer { stream.close() }
    let task = Task {
      for try await _ in stream.bytes {}
    }
    await fulfillment(of: [SuspendedRequest.started], timeout: 3)
    task.cancel()
    await fulfillment(of: [SuspendedRequest.stopped], timeout: 3)
    _ = try await task.value
  }
}

private final class SuspendedRequest: URLProtocol {
  static let started = XCTestExpectation(description: "Data task started")
  static let stopped = XCTestExpectation(description: "URLProtocol was cancelled")
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() { Self.started.fulfill() }
  override func stopLoading() { Self.stopped.fulfill() }
}
