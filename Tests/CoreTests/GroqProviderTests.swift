import XCTest

@testable import JarvisCore

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// Private in-process responder. No real key, endpoint, or network in the transport test.
private final class StubHTTP: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    let code = Int(url.lastPathComponent) ?? 200
    let mime =
      url.lastPathComponent == "bad" ? "application/json" : "text/event-stream; charset=utf-8"
    let response = HTTPURLResponse(
      url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if code == 200 {
      let packet = try! SSEFixture.packet(content: "Привет!", finish: "stop") + SSEFixture.done
      client?.urlProtocol(self, didLoad: packet.prefix(9))
      client?.urlProtocol(self, didLoad: packet.dropFirst(9))
    }
    client?.urlProtocolDidFinishLoading(self)
  }
}

private actor OpenCount {
  var n = 0
  func opened() { n += 1 }
}

final class GroqProviderTests: XCTestCase {
  func testActualURLSessionDelegateOffline() async throws {
    for path in ["200", "bad", "401", "402", "403", "429", "502"] {
      let cfg = URLSessionConfiguration.ephemeral
      cfg.protocolClasses = [StubHTTP.self]
      let request = URLRequest(url: URL(string: "https://stub.invalid/" + path)!)
      let stream = GroqConnection.connect(request, configuration: cfg)
      defer { stream.close() }
      var d = GroqStreamDecoder()
      do {
        for try await data in stream.bytes { try d.push(data) }
        XCTAssertEqual(path, "200")
        XCTAssertEqual(try d.result(), .text("Привет!"))
      } catch {
        XCTAssertNotEqual(path, "200")
        XCTAssertEqual(error as? ServiceError, ServiceError(Int(path) ?? 200))
      }
    }
  }

  func testRequestContractAndPrivacy() throws {
    let key = GroqConfig.keyPrefix + UUID().uuidString
    let r = try GroqProvider.request(.question("Вопрос", context: []), key: key, short: true)
    XCTAssertEqual(r.url?.host, "api.groq.com")
    XCTAssertEqual(r.url?.scheme, "https")
    XCTAssertNil(r.url?.query)
    XCTAssertEqual(r.httpMethod, "POST")
    XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer " + key)
    let raw = try XCTUnwrap(r.httpBody)
    XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains(key))
    let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
    XCTAssertEqual(obj["model"] as? String, GroqConfig.model)
    XCTAssertEqual(obj["stream"] as? Bool, true)
    XCTAssertEqual(obj["max_completion_tokens"] as? Int, 512)
    XCTAssertEqual(obj["include_reasoning"] as? Bool, false)
    XCTAssertEqual(obj["parallel_tool_calls"] as? Bool, false)
    let tools = try XCTUnwrap(obj["tools"] as? [[String: Any]])
    XCTAssertEqual(
      tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String },
      ["timer", "note", "todo", "brightness"])
    XCTAssertThrowsError(
      try GroqProvider.request(.question(key, context: []), key: key, short: true))
    XCTAssertThrowsError(
      try GroqProvider.request(.question("Фраза", context: []), key: key + "\n", short: true))
  }

  @MainActor func testPartialUpdatesAndNoRetryAfterText() async throws {
    let count = OpenCount()
    let provider = GroqProvider { _ in
      await count.opened()
      let a = try SSEFixture.packet(content: "Уже")
      let b = try SSEFixture.packet(content: " видно.")
      return GroqConnection(
        AsyncThrowingStream {
          $0.yield(a)
          $0.yield(b)
          $0.finish(throwing: URLError(.networkConnectionLost))
        })
    }
    var seen = [String]()
    do {
      _ = try await provider.answer(
        .question("Тест", context: []), key: GroqConfig.keyPrefix + UUID().uuidString, short: false
      ) { seen.append($0) }
      XCTFail()
    } catch { XCTAssertEqual(error as? ServiceError, .offline) }
    XCTAssertEqual(seen, ["Уже", "Уже видно."])
    let n = await count.n
    XCTAssertEqual(n, 1)
  }

  @MainActor func testToolReportDoesNotChainNewCalls() async throws {
    let call = try GroqCall(id: "sample", name: "timer", arguments: #"{"seconds":60}"#)
    let report = ToolReport(prompt: "Одна минута", call: call, status: .denied)
    let provider = GroqProvider { r in
      let obj = try XCTUnwrap(
        JSONSerialization.jsonObject(with: try XCTUnwrap(r.httpBody)) as? [String: Any])
      XCTAssertEqual(obj["tool_choice"] as? String, "none")
      let messages = try XCTUnwrap(obj["messages"] as? [[String: Any]])
      XCTAssertEqual(
        messages.compactMap { $0["role"] as? String }, ["system", "user", "assistant", "tool"])
      XCTAssertEqual(messages.last?["content"] as? String, #"{"status":"denied"}"#)
      XCTAssertEqual(messages.last?["tool_call_id"] as? String, call.id)
      let data = try SSEFixture.call("timer", call.arguments)
      return GroqConnection(
        AsyncThrowingStream {
          $0.yield(data)
          $0.finish()
        })
    }
    do {
      _ = try await provider.answer(
        .report(report), key: GroqConfig.keyPrefix + UUID().uuidString, short: true
      ) { _ in XCTFail() }
      XCTFail()
    } catch { XCTAssertEqual(error as? ServiceError, .malformed) }
  }

  func testSpokenSentencesOnce() {
    var q = SpeechQueue()
    q.append("Значение 3.14", final: false)
    XCTAssertNil(q.take())
    q.append("Значение 3.14. Что", final: false)
    XCTAssertEqual(q.take(), "Значение 3.14.")
    XCTAssertNil(q.take())
    let final = "Значение 3.14. Что дальше?\nЕщё"
    q.append(final, final: false)
    q.append(final, final: true)
    q.append(final, final: true)
    XCTAssertEqual(q.take(), "Что дальше?")
    XCTAssertEqual(q.take(), "Ещё")
    XCTAssertNil(q.take())
  }
}
