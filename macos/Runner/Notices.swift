// WHAT: Benachrichtigungen des Systems – ohne Inhalt, ohne Dateinamen, immer lautlos (PLAN D5).
// WHY: Texte kommen aus Dart, damit keine Benachrichtigung Inhalt oder Dateinamen zeigt.
import Cocoa
import UserNotifications

final class Notices: NSObject, UNUserNotificationCenterDelegate {
  /// Tipp auf eine Benachrichtigung: Aktion und (bei „Kopieren") das Element.
  var onTap: ((_ action: String, _ itemId: String?) -> Void)?

  private let center = UNUserNotificationCenter.current()

  override init() {
    super.init()
    center.delegate = self
  }

  func requestPermission() {
    // Nur Anzeige: kein Ton, kein Zähler am Dock-Symbol.
    center.requestAuthorization(options: [.alert]) { _, _ in }
  }

  /// Eine Benachrichtigung mit demselben [key] wird ersetzt (PLAN D30).
  func show(key: String, title: String, text: String, action: String, itemId: String?) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    content.sound = nil
    var info: [String: String] = ["action": action]
    if let itemId = itemId {
      info["itemId"] = itemId
    }
    content.userInfo = info
    center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
  }

  func cancel(key: String) {
    center.removeDeliveredNotifications(withIdentifiers: [key])
    center.removePendingNotificationRequests(withIdentifiers: [key])
  }

  /// App ist vorn: kein Banner (die App zeigt die Meldung selbst), aber Eintrag in der Mitteilungszentrale.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    if let action = info["action"] as? String {
      let itemId = info["itemId"] as? String
      DispatchQueue.main.async { self.onTap?(action, itemId) }
    }
    completionHandler()
  }
}
