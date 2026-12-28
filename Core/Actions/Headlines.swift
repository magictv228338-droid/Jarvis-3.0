import Foundation

#if canImport(FoundationXML)
  import FoundationXML
#endif
#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

enum Headlines {
  static let feed = URL(string: "https://news.google.com/rss?hl=ru&gl=RU&ceid=RU:ru")!
  static let maxBytes = 1_000_000
  static func read() async -> Outcome {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpShouldSetCookies = false
    config.timeoutIntervalForResource = 15
    let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let failure = Outcome(.error, "Не удалось получить заголовки Google Новостей.")
    do {
      #if os(iOS) || os(macOS)
        let (bytes, response) = try await session.bytes(from: feed)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
          response.expectedContentLength <= maxBytes
        else { return failure }
        var data = Data()
        for try await byte in bytes {
          guard data.count < maxBytes else { return failure }
          data.append(byte)
        }
      #else
        let (data, response) = try await session.data(from: feed)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return failure }
      #endif
      try Task.checkCancellation()
      let titles = parse(data)
      guard !titles.isEmpty else { return failure }
      return Outcome(.success, "Google Новости\n" + titles.joined(separator: "\n"))
    } catch { return failure }
  }
  static func parse(_ data: Data) -> [String] {
    guard data.count <= maxBytes, let src = String(data: data, encoding: .utf8),
      !src.contains("\0"), !src.localizedCaseInsensitiveContains("<!DOCTYPE"),
      !src.localizedCaseInsensitiveContains("<!ENTITY")
    else { return [] }
    let reader = Reader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    parser.delegate = reader
    return parser.parse() ? reader.titles : []
  }
  private final class Reader: NSObject, XMLParserDelegate {
    var titles: [String] = []
    private var stack: [String] = []
    private var current = ""
    private let titlePath = ["rss", "channel", "item", "title"]
    func parser(
      _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
      qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]
    ) {
      guard stack.count < 24 else {
        parser.abortParsing()
        return
      }
      stack.append(elementName)
      if stack == titlePath { current = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
      if stack == titlePath, current.count < 300 { current += String(string.prefix(300)) }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
      self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }
    func parser(
      _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
      qualifiedName qName: String?
    ) {
      if stack == titlePath, titles.count < 3 {
        let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if Router.safe(t, limit: 300) && !titles.contains(t) { titles.append(t) }
      }
      if !stack.isEmpty { stack.removeLast() }
    }
  }
}
