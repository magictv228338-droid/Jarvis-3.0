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

  static func connect(_ request: URLRequest, configuration: URLSessionConfiguration? = nil)
    -> Self
  {
    if let configuration {
      return SessionPool(configuration).open(request, disposable: true)
    }
    return SessionPool.shared.open(request, disposable: false)
  }
}

// Reuse TLS and HTTP/2. Session delegates outlive individual requests, so detach
// each continuation on completion, cancellation or stream overflow.
private final class SessionPool: Sendable {
  static let shared = SessionPool(.ephemeral)
  let session: URLSession
  let listener = EventListener()
  init(_ configuration: URLSessionConfiguration) {
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForResource = 35
    configuration.httpMaximumConnectionsPerHost = 2
    session = URLSession(configuration: configuration, delegate: listener, delegateQueue: nil)
  }
  func open(_ request: URLRequest, disposable: Bool) -> GroqConnection {
    let pair = GroqConnection.Bytes.makeStream(bufferingPolicy: .bufferingOldest(512))
    let task = session.dataTask(with: request)
    let id = task.taskIdentifier
    listener.add(id, pair.continuation)
    let close: @Sendable () -> Void = { [weak task, listener, session] in
      listener.remove(id)?.finish()
      task?.cancel()
      if disposable { session.invalidateAndCancel() }
    }
    pair.continuation.onTermination = { _ in close() }
    task.resume()
    return GroqConnection(pair.stream, close: close)
  }
}

private final class EventListener: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  typealias Sink = GroqConnection.Bytes.Continuation
  private let lock = NSLock()
  private var sinks: [Int: Sink] = [:]
  private var totals: [Int: Int] = [:]
  func add(_ id: Int, _ sink: Sink) {
    lock.lock()
    defer { lock.unlock() }
    sinks[id] = sink
    totals[id] = 0
  }
  func remove(_ id: Int) -> Sink? {
    lock.lock()
    defer { lock.unlock() }
    totals[id] = nil
    return sinks.removeValue(forKey: id)
  }
  private func accepting(_ id: Int, _ bytes: Int) -> Sink? {
    lock.lock()
    defer { lock.unlock() }
    guard let total = totals[id], bytes <= 1_500_000 - total else { return nil }
    totals[id] = total + bytes
    return sinks[id]
  }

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
      remove(dataTask.taskIdentifier)?.finish(throwing: ServiceError(code))
      return
    }
    completionHandler(.allow)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard let sink = accepting(dataTask.taskIdentifier, data.count) else {
      remove(dataTask.taskIdentifier)?.finish(throwing: ServiceError.malformed)
      dataTask.cancel()
      return
    }
    if case .dropped = sink.yield(data) {
      sink.finish(throwing: ServiceError.malformed)
      dataTask.cancel()
    }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let sink = remove(task.taskIdentifier) else { return }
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
