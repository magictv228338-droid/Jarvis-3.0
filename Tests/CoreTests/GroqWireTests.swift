import XCTest

@testable import JarvisCore

enum SSEFixture {
  static func packet(content: String? = nil, call: [String: Any]? = nil, finish: String? = nil)
    throws -> Data
  {
    var delta: [String: Any] = [:]
    if let content { delta["content"] = content }
    if let call { delta["tool_calls"] = [call] }
    var choice: [String: Any] = ["index": 0, "delta": delta]
    if let finish { choice["finish_reason"] = finish }
    let json = try JSONSerialization.data(withJSONObject: ["choices": [choice]])
    return Data("data: ".utf8) + json + Data("\r\n\r\n".utf8)
  }
  static let done = Data("data: [DONE]\n\n".utf8)
  static func call(_ name: String, _ args: String) throws -> Data {
    let first = try packet(call: [
      "index": 0, "id": "call_1", "type": "function",
      "function": ["name": String(name.prefix(2)), "arguments": String(args.prefix(5))],
    ])
    return first
      + (try packet(
        call: [
          "index": 0,
          "function": ["name": String(name.dropFirst(2)), "arguments": String(args.dropFirst(5))],
        ], finish: "tool_calls")) + done
  }
}
final class GroqWireTests: XCTestCase {
  func testFragmentedText() throws {
    var d = GroqStreamDecoder()
    let prefix = Data(": heartbeat\n\n".utf8) + (try SSEFixture.packet(content: "Привет"))
    for b in prefix { try d.push(Data([b])) }
    XCTAssertEqual(d.text, "Привет")
    XCTAssertThrowsError(try d.result())
    try d.push(SSEFixture.packet(content: " 👋", finish: "stop") + SSEFixture.done)
    XCTAssertEqual(try d.result(), .text("Привет 👋"))
  }
  func testFragmentedTools() throws {
    for (name, args, expected) in [
      ("timer", #"{"seconds":300}"#, Command.timer(300)),
      ("note", #"{"text":"Чай"}"#, .note("Чай")), ("todo", #"{"text":"Урок"}"#, .todo("Урок")),
      ("brightness", #"{"percent":50}"#, .device(try XCTUnwrap(DevicePlan([.brightness(50)])))),
    ] {
      let bytes = try SSEFixture.call(name, args)
      var d = GroqStreamDecoder()
      for b in bytes { try d.push(Data([b])) }
      guard case .proposal(let call) = try d.result() else { return XCTFail() }
      XCTAssertEqual(call.command, expected)
    }
  }
  func testFailClosed() throws {
    func decode(_ data: Data) throws -> GroqReply {
      var d = GroqStreamDecoder()
      try d.push(data)
      return try d.result()
    }
    let call = try SSEFixture.call("timer", #"{"seconds":1}"#)
    XCTAssertThrowsError(try decode(call.dropLast(SSEFixture.done.count)))
    XCTAssertThrowsError(try decode(SSEFixture.packet(call: ["index": 1]) + call))
    XCTAssertThrowsError(try decode(SSEFixture.packet(content: "Уже выполнено") + call))
    XCTAssertThrowsError(
      try decode(SSEFixture.packet(content: "оборван", finish: "length") + SSEFixture.done))
    XCTAssertThrowsError(try decode(SSEFixture.call("shell", "{}")))
    XCTAssertThrowsError(try decode(SSEFixture.call("note", #"{"text":""}"#)))
    XCTAssertThrowsError(
      try decode(Data("data: {\"error\":{\"code\":\"rate_limit_exceeded\"}}\n\n".utf8))
    ) { XCTAssertEqual($0 as? ServiceError, .quota) }
  }
}
