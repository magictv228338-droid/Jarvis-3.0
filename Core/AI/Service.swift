import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

enum ServiceError: Error, Equatable {
  case key, denied, quota, offline, busy, malformed
  init(_ code: Int) {
    switch code {
    case 401: self = .key
    case 403: self = .denied
    case 402, 429: self = .quota
    case 500...599: self = .busy
    default: self = .malformed
    }
  }
  var message: String {
    switch self {
    case .key: "Проверьте или замените ключ Groq."
    case .denied: "Нет доступа к Groq. Проверьте регион и разрешения проекта."
    case .quota: "Исчерпан лимит Groq. Автоматические запросы остановлены."
    case .offline: "Нет подключения. Доступны локальные команды."
    case .busy: "Сервис временно недоступен."
    case .malformed: "Не удалось получить допустимый ответ. Проверьте модель и доступ."
    }
  }
}
final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
