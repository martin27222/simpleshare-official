// WHAT: Lebenslauf der App auf dem Mac: läuft ohne Fenster weiter (Menüleiste, Empfang), nimmt Dateien über Dock, „Öffnen mit" und das Dienste-Menü an (PLAN D15, D27).
// WHY: Empfang und Menüleiste laufen ohne Fenster weiter; jede Datei geht als Kopie an Dart (Storage.copyIn).
import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var activity: NSObjectProtocol?

  /// WHY nein: Fenster zu heißt nicht App aus – Empfang und Menüleiste laufen weiter (PLAN D27).
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.servicesProvider = self
    // WHY: ohne sichtbares Fenster drosselt macOS sonst Timer und Netz der App („App Nap");
    // Abruf-Takt und Empfang würden unzuverlässig.  Der Ruhezustand des Rechners bleibt erlaubt.
    activity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep, reason: "Empfang und Abruf")
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { _ in Bridge.shared.wokeUp() }
  }

  /// Drop auf das Dock-Symbol oder den Cmd-Tab-Umschalter, Finder „Öffnen mit".
  override func application(_ application: NSApplication, open urls: [URL]) {
    Bridge.shared.share(urls: urls)
  }

  /// Klick auf das Dock-Symbol bei geschlossenem Fenster.
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    Bridge.shared.showWindow(forSend: false)
    return true
  }

  /// Dienste-Menü (Name steht in `Info.plist` unter `NSServices`).
  @objc func sendViaService(
    _ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>
  ) {
    let urls =
      pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
      as? [URL] ?? []
    if !urls.isEmpty {
      Bridge.shared.share(urls: urls)
    } else if let text = pboard.string(forType: .string), !text.isEmpty {
      Bridge.shared.share(text: text)
    }
  }
}
