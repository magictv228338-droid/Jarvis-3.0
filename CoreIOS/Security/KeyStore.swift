import Foundation
import Security

enum KeyStore {
  private static var match: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Bundle.main.bundleIdentifier ?? "Jarvis3",
      kSecAttrAccount as String: "groq",
      kSecAttrSynchronizable as String: false,
    ]
  }
  static func read() -> String? {
    var query = match
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data,
      let key = String(data: data, encoding: .utf8), GroqConfig.validKey(key)
    else { return nil }
    return key
  }
  static func set(_ value: String?) -> Bool {
    guard let value else {
      let code = SecItemDelete(match as CFDictionary)
      return code == errSecSuccess || code == errSecItemNotFound
    }
    guard GroqConfig.validKey(value) else { return false }
    let attrs = [
      kSecValueData as String: Data(value.utf8) as Any,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as Any,
    ]
    let code = SecItemUpdate(match as CFDictionary, attrs as CFDictionary)
    if code == errSecItemNotFound {
      return SecItemAdd(match.merging(attrs) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    return code == errSecSuccess
  }
}
