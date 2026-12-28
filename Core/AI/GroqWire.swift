import Foundation

enum GroqConfig {
  static let model = "openai/gpt-oss-20b"
  static let endpoint = URL(string: "https://api.groq.com/openai/v1/chat/completions")!
  static let keyPrefix = "gsk_"
  static func validKey(_ value: String) -> Bool {
    value.hasPrefix(keyPrefix) && (24...256).contains(value.utf8.count)
      && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) }
  }
}

struct GroqCall: Equatable, Sendable {
  let id: String
  let name: String
  let arguments: String
  let command: Command

  static var declarations: [[String: Any]] {
    func tool(_ name: String, _ info: String, _ field: String, _ schema: [String: Any]) -> [String:
      Any]
    {
      let parameters: [String: Any] = [
        "type": "object", "properties": [field: schema], "required": [field],
        "additionalProperties": false,
      ]
      let fn: [String: Any] = ["name": name, "description": info, "parameters": parameters]
      return ["type": "function", "function": fn]
    }
    let text: [String: Any] = ["type": "string", "minLength": 1, "maxLength": 200]
    return [
      tool(
        "timer", "Предложить таймер Jarvis. Только явная длительность в секундах.", "seconds",
        ["type": "integer", "minimum": 1, "maximum": 86400]),
      tool("note", "Предложить локальную заметку Jarvis с указанным текстом.", "text", text),
      tool("todo", "Предложить локальную задачу Jarvis с указанным текстом.", "text", text),
      tool(
        "brightness", "Предложить яркость экрана. Только явно заданный процент.", "percent",
        ["type": "integer", "minimum": 0, "maximum": 100]),
    ]
  }

  init(id: String, name: String, arguments: String) throws {
    guard !id.isEmpty, id.utf8.count <= 160,
      id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }),
      arguments.utf8.count <= 4096,
      let fields = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
      fields.count == 1
    else { throw ServiceError.malformed }
    func integer(_ key: String) -> Int? {
      guard let n = fields[key] as? NSNumber, String(cString: n.objCType) != "c" else { return nil }
      return Int(n.stringValue)
    }
    switch name {
    case "timer":
      guard let i = integer("seconds"), (1...86400).contains(i) else {
        throw ServiceError.malformed
      }
      command = .timer(i)
    case "brightness":
      guard let amount = integer("percent"), let plan = DevicePlan([.brightness(amount)]) else {
        throw ServiceError.malformed
      }
      command = .device(plan)
    case "note", "todo":
      guard let t = fields["text"] as? String, Router.safe(t) else { throw ServiceError.malformed }
      command = name == "note" ? .note(t) : .todo(t)
    default: throw ServiceError.malformed
    }
    self.id = id
    self.name = name
    self.arguments = String(
      decoding: try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
      as: UTF8.self)
  }
}

enum GroqReply: Equatable, Sendable {
  case text(String)
  case proposal(GroqCall)
}

// Bytes are not necessarily aligned to UTF-8 code points, SSE lines, or function arguments.
struct GroqStreamDecoder {
  private struct Chunk: Decodable {
    struct Choice: Decodable {
      struct Delta: Decodable {
        struct Call: Decodable {
          struct Function: Decodable {
            let name: String?
            let arguments: String?
          }
          let index: Int?
          let type: String?
          let id: String?
          let function: Function?
        }
        let content: String?
        let tool_calls: [Call]?
      }
      let index: Int?
      let delta: Delta?
      let finish_reason: String?
    }
    let choices: [Choice]?
    let error: Failure?
    struct Failure: Decodable {
      let type: String?
      let code: String?
    }
  }
  private var line = Data()
  private var fields = [String]()
  private var total = 0
  private var name = ""
  private var arguments = ""
  private var toolID = ""
  private var sawTool = false
  private var finish: String?
  private(set) var text = ""
  private(set) var done = false
  private(set) var received = false
  mutating func push(_ data: Data) throws {
    total += data.count
    guard total <= 1_500_000 else { throw ServiceError.malformed }
    for b in data {
      if b == 10 {
        if line.last == 13 { line.removeLast() }
        guard let s = String(data: line, encoding: .utf8) else { throw ServiceError.malformed }
        line.removeAll(keepingCapacity: true)
        if s.isEmpty {
          if !fields.isEmpty {
            try consume(fields.joined(separator: "\n"))
            fields.removeAll(keepingCapacity: true)
          }
        } else if s.hasPrefix("data:") {
          fields.append(String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces))
        }
      } else {
        guard line.count < 65536 else { throw ServiceError.malformed }
        line.append(b)
      }
    }
  }

  private mutating func consume(_ data: String) throws {
    guard !done else { throw ServiceError.malformed }
    received = true
    if data == "[DONE]" {
      done = true
      return
    }
    guard let event = try? JSONDecoder().decode(Chunk.self, from: Data(data.utf8)) else {
      throw ServiceError.malformed
    }
    if let failure = event.error {
      if failure.code == "rate_limit_exceeded" || failure.type == "rate_limit_error" {
        throw ServiceError.quota
      }
      throw ServiceError.malformed
    }
    guard let choices = event.choices else { throw ServiceError.malformed }
    if choices.isEmpty { return }
    guard finish == nil, choices.count == 1, let c = choices.first, (c.index ?? 0) == 0 else {
      throw ServiceError.malformed
    }
    if let part = c.delta?.content, !part.isEmpty {
      guard !sawTool, text.utf8.count + part.utf8.count <= 24000 else {
        throw ServiceError.malformed
      }
      text += part
      guard !Router.looksSensitive(text) else { throw ServiceError.malformed }
    }
    for call in c.delta?.tool_calls ?? [] {
      guard (call.index ?? 0) == 0, call.type == nil || call.type == "function",
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { throw ServiceError.malformed }
      if let id = call.id, !id.isEmpty {
        guard toolID.isEmpty else { throw ServiceError.malformed }
        toolID = id
      }
      sawTool = true
      name += call.function?.name ?? ""
      arguments += call.function?.arguments ?? ""
      guard name.utf8.count <= 32, arguments.utf8.count <= 4096 else {
        throw ServiceError.malformed
      }
    }
    if let reason = c.finish_reason {
      guard reason == "stop" || reason == "tool_calls" else { throw ServiceError.malformed }
      finish = reason
    }
  }
  func result() throws -> GroqReply {
    guard done else { throw ServiceError.malformed }
    if sawTool {
      guard finish == "tool_calls" else { throw ServiceError.malformed }
      return .proposal(try GroqCall(id: toolID, name: name, arguments: arguments))
    }
    guard finish == "stop", !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ServiceError.malformed
    }
    return .text(text)
  }
}
