import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

struct GroqConnection: Sendable {
  typealias Bytes = AsyncThrowingStream<Data, Error>
  let bytes: Bytes
  let close: @Sendable () -> Void
  init(_ bytes: Bytes, close: @escaping @Sendable () -> Void = {}) {
    self.bytes = bytes
    self.close = close
  }

  static func connect(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral)
    -> Self
  {
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForResource = 35
    let pair = Bytes.makeStream(bufferingPolicy: .bufferingOldest(512))
    let listener = EventListener(pair.continuation)
    let session = URLSession(configuration: configuration, delegate: listener, delegateQueue: nil)
    let task = session.dataTask(with: request)
    pair.continuation.onTermination = { [weak session] _ in session?.invalidateAndCancel() }
    task.resume()
    return Self(pair.stream) { session.invalidateAndCancel() }
  }
}

private final class EventListener: NSObject, URLSessionDataDelegate {
  private let sink: GroqConnection.Bytes.Continuation
  init(_ sink: GroqConnection.Bytes.Continuation) { self.sink = sink }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200, response.mimeType?.lowercased() == "text/event-stream" else {
      completionHandler(.cancel)
      sink.finish(throwing: ServiceError(code))
      return
    }
    completionHandler(.allow)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    if case .dropped = sink.yield(data) {
      sink.finish(throwing: ServiceError.malformed)
      dataTask.cancel()
    }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    if let error { sink.finish(throwing: error) } else { sink.finish() }
  }
}

// A conservative local brake, independent of Groq's organisation-wide limits.
// This does not identify a paid account. Cloud access also requires Free Plan confirmation in UI.
actor RequestBudget {
  static let shared = RequestBudget()
  private var times: [Double]
  private let persist: Bool
  private static let key = "groq.requestTimes.v1"
  init(persist: Bool = true) {
    self.persist = persist
    times = persist ? (UserDefaults.standard.array(forKey: Self.key) as? [Double] ?? []) : []
  }
  func reserve(now: TimeInterval = Date().timeIntervalSince1970) throws {
    times.removeAll { now - $0 >= 86400 }
    guard times.count < 100, times.filter({ now - $0 < 60 }).count < 10 else {
      throw ServiceError.quota
    }
    times.append(now)
    if persist { UserDefaults.standard.set(times, forKey: Self.key) }
  }
}
