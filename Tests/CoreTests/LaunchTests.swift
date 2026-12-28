import XCTest

@testable import JarvisCore

final class LaunchTests: XCTestCase {
  func testLaunchExactlyOnceInForeground() {
    var q = LaunchQueue()
    q.request(.voice, at: 1)
    XCTAssertNil(q.consume(active: false, at: 2))
    q.request(.voice, at: 2)
    XCTAssertEqual(q.consume(active: true, at: 3), .voice)
    XCTAssertNil(q.consume(active: true, at: 3))
    q.request(.voice, at: 10)
    XCTAssertEqual(q.consume(active: true, at: 19), .open)
    q.request(.voice, at: 20)
    q.cancel()
    XCTAssertNil(q.consume(active: true, at: 21))
  }
  func testURLCannotRequestMicrophone() throws {
    var q = LaunchQueue()
    for raw in [
      "jarvis3://voice", "jarvis3://open?run=1", "jarvis3://open#voice", "https://example.org",
    ] {
      q.handle(try XCTUnwrap(URL(string: raw)))
      XCTAssertNil(q.consume(active: true))
    }
    q.handle(try XCTUnwrap(URL(string: "jarvis3://open")))
    XCTAssertEqual(q.consume(active: true), .open)
    XCTAssertEqual(Router().parse("Джарвис, давай поговорим"), .conversation)
    XCTAssertEqual(Router().parse("Проверка связи"), .voiceTest)
  }
}
