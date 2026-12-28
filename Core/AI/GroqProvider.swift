import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

struct GroqTurn: Sendable, Equatable {
  let question: String
  let answer: String
}

struct ToolReport: Sendable {
  let prompt: String
  let call: GroqCall
  let status: Status
}

enum GroqInput: Sendable {
  case question(String, context: [GroqTurn])
  case report(ToolReport)
}

typealias StreamUpdate = @MainActor @Sendable (String) -> Void
protocol AIProvider: Sendable {
  func answer(_ input: GroqInput, key: String, short: Bool, update: @escaping StreamUpdate)
    async throws -> GroqReply
}

struct GroqProvider: AIProvider {
  typealias Transport = @Sendable (URLRequest) async throws -> GroqConnection
  private let open: Transport
  init() {
    self.open = { request in
      try await RequestBudget.shared.reserve()
      try Task.checkCancellation()
      return GroqConnection.connect(request)
    }
  }
  init(open: @escaping Transport) { self.open = open }

  static func request(_ input: GroqInput, key: String, short: Bool) throws -> URLRequest {
    guard GroqConfig.validKey(key) else { throw ServiceError.key }
    let instruction =
      "Ты Джарвис. Отвечай по-русски " + (short ? "в 1–2 предложениях." : "подробно.")
      + " Для действия только по прямой просьбе предложи ровно одну функцию без пояснений. Не выдумывай параметры. Не утверждай, что действие выполнено, пока нет статуса инструмента. Если есть статус, кратко объясни его."
    var messages: [[String: Any]] = [["role": "system", "content": instruction]]
    var body: [String: Any] = [
      "model": GroqConfig.model, "stream": true, "reasoning_effort": "low",
      "include_reasoning": false, "max_completion_tokens": short ? 512 : 1024,
    ]
    switch input {
    case .question(let prompt, let context):
      guard Router.safe(prompt, limit: 1500) else { throw ServiceError.malformed }
      for turn in context.suffix(2) {
        guard Router.safe(turn.question, limit: 1500), !Router.looksSensitive(turn.answer) else {
          throw ServiceError.malformed
        }
        messages.append(["role": "user", "content": String(turn.question.prefix(400))])
        messages.append(["role": "assistant", "content": String(turn.answer.prefix(600))])
      }
      messages.append(["role": "user", "content": prompt])
      body["tools"] = GroqCall.declarations
      body["tool_choice"] = "auto"
      body["parallel_tool_calls"] = false
    case .report(let report):
      guard Router.safe(report.prompt, limit: 1500) else { throw ServiceError.malformed }
      messages.append(["role": "user", "content": report.prompt])
      let call = report.call
      let record: [String: Any] = [
        "id": call.id, "type": "function",
        "function": ["name": call.name, "arguments": call.arguments],
      ]
      messages.append(["role": "assistant", "tool_calls": [record]])
      // No device result strings, notes, calendar records, or permission details.
      messages.append([
        "role": "tool", "tool_call_id": call.id,
        "content": "{\"status\":\"\(report.status.rawValue)\"}",
      ])
      body["tools"] = GroqCall.declarations
      body["tool_choice"] = "none"
    }
    body["messages"] = messages
    var request = URLRequest(url: GroqConfig.endpoint, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  func answer(_ input: GroqInput, key: String, short: Bool, update: @escaping StreamUpdate)
    async throws -> GroqReply
  {
    let request = try Self.request(input, key: key, short: short)
    for attempt in 0...1 {
      try Task.checkCancellation()
      var decoder = GroqStreamDecoder()
      do {
        let connection = try await open(request)
        defer { connection.close() }
        var shown = ""
        for try await data in connection.bytes {
          try Task.checkCancellation()
          try decoder.push(data)
          if decoder.text != shown {
            shown = decoder.text
            await update(shown)
          }
          if decoder.done { break }
        }
        try Task.checkCancellation()
        let result = try decoder.result()
        if case .report = input, case .proposal = result { throw ServiceError.malformed }
        return result
      } catch {
        if error is CancellationError || Task.isCancelled { throw CancellationError() }
        let issue = error as? ServiceError ?? .offline
        guard attempt == 0, !decoder.received, issue == .busy || issue == .offline else {
          throw issue
        }
        try await Task.sleep(for: .milliseconds(500))
      }
    }
    throw ServiceError.offline
  }
}
