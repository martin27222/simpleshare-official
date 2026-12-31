// WHAT: Geheimnisse (Geräteschlüssel, Gruppenschlüssel, Fastmail-Passwort) im Schlüsselbund von macOS.
// WHY: Schlüsselbund statt Datei: verschlüsselt mit dem Anmeldepasswort; macOS gibt einen Eintrag nur an die App heraus, die ihn angelegt hat (geprüft über ihre Signatur).
import Foundation
import Security

final class Secrets {
  /// Fester Name statt Bundle-Kennung: die Einträge bleiben auffindbar, auch wenn sich die
  /// Kennung je ändert.
  private static let service = "com.martin27222.simpleshare"

  private func query(_ key: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: Secrets.service,
      kSecAttrAccount as String: key,
    ]
  }

  /// `nil` = kein Eintrag.
  func read(_ key: String) throws -> String? {
    var request = query(key)
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &item)
    if status == errSecItemNotFound {
      return nil
    }
    guard status == errSecSuccess, let data = item as? Data,
      let value = String(data: data, encoding: .utf8)
    else {
      throw BridgeError("Schlüsselbund lesen: Status \(status)")
    }
    return value
  }

  func write(_ key: String, value: String) throws {
    let data = Data(value.utf8)
    var status = SecItemUpdate(
      query(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status == errSecItemNotFound {
      var item = query(key)
      item[kSecValueData as String] = data
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else {
      throw BridgeError("Schlüsselbund schreiben: Status \(status)")
    }
  }

  func delete(_ key: String) throws {
    let status = SecItemDelete(query(key) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw BridgeError("Schlüsselbund löschen: Status \(status)")
    }
  }
}
