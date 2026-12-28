import XCTest

@testable import JarvisCore

final class LatencyTests: XCTestCase {
  func testNearestRankAndWindow() {
    var stats = Latency()
    stats.record(.local, from: 10, to: 1)
    XCTAssertEqual(stats.summary(.local), "Ещё нет измерений")
    for ms in 1...19 { stats.record(.local, from: 0, to: Double(ms) / 1000) }
    XCTAssertFalse(stats.summary(.local).contains("p95"))
    stats.record(.local, from: 0, to: 0.020)
    XCTAssertEqual(stats.summary(.local), "20 измерений • p50 10,0 мс • p95 19,0 мс")
    for _ in 1...100 { stats.record(.local, from: 0, to: 0.5) }
    XCTAssertEqual(stats.summary(.local), "100 измерений • p50 500,0 мс • p95 500,0 мс")
    XCTAssertEqual(stats.summary(.microphone), "Ещё нет измерений")
  }
}
