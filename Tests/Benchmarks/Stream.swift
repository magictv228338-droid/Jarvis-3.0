import Foundation

@main struct StreamBench {
  @MainActor static func main() async throws {
    let chunks = (0..<300).map { _ in
      Data("data: {\"choices\":[{\"delta\":{\"content\":\"да \"}}]}\n\n".utf8)
    } + [Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8)]
    let p = GroqProvider { _ in
      GroqConnection(AsyncThrowingStream { c in
        for d in chunks { c.yield(d) }
        c.finish()
      })
    }
    for _ in 1...5 {
      let start = ProcessInfo.processInfo.systemUptime
      var count = 0
      let result = try await p.answer(.question("Тест", context: []),
        key: GroqConfig.keyPrefix + UUID().uuidString, short: true) { _ in count += 1 }
      guard case .text(let s) = result, s == String(repeating: "да ", count: 300) else { fatalError() }
      print("SSE updates", count, "ms", (ProcessInfo.processInfo.systemUptime - start)*1000)
    }
  }
}
