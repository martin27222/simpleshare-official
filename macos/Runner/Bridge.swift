// WHAT: Brücke zwischen Dart und macOS: EIN Kanal, über den Dart Aufträge erteilt und macOS Ereignisse meldet (Gegenstück zu `Bridge.kt`; Dart-Seite: `lib/platform/channel_platform.dart`).
// WHY: nur ausführen: jede Entscheidung fällt in Dart (`lib/app`); hier steht kein „wenn … dann" über Einstellungen oder Inhalte (Constitution: Entscheiden ≠ Ausführen).
import Cocoa
import FlutterMacOS

/// Fehler eines Auftrags; die Meldung geht an Dart (dort nur im Debug-Log sichtbar).
struct BridgeError: Error, CustomStringConvertible {
  let description: String

  init(_ description: String) {
    self.description = description
  }
}

final class Bridge {
  static let shared = Bridge()

  private static let channelName = "simpleshare/platform"

  // WHY eine Warteschlange: Datei-Aufträge laufen nacheinander und nie auf dem Haupt-Thread.
  private let io = DispatchQueue(label: "simpleshare.io")
  private let storage = Storage()
  private let secrets = Secrets()
  private let notices = Notices()
  private let hotkey = Hotkey()
  private let statusMenu = StatusMenu()
  private lazy var clipboard: ClipboardBox = ClipboardBox(storage: storage)
  private lazy var network: NetworkWatch = NetworkWatch { [weak self] in
    self?.emit("networkChanged", nil)
  }

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var waitingForDart: [() -> Void] = []

  /// Das Fenster wurde nur für eine Auswahl nach vorn geholt → danach wieder verbergen.
  private var hideAfterSend = false

  private init() {}

  /// Verbindet den Kanal.  Einmal je Prozess, vom Fenster gerufen.
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Bridge.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    self.channel = channel
    notices.onTap = { [weak self] action, itemId in self?.noticeTapped(action: action, itemId: itemId) }
    // WHY schon jetzt: die Beobachtung braucht einen Moment, bis sie den ersten Stand kennt.
    _ = network
    io.async { self.storage.clearIncoming() }
  }

  // MARK: - macOS → Dart

  /// Ruft Dart, sobald dessen Seite des Kanals steht.
  private func whenDartReady(_ call: @escaping () -> Void) {
    if dartReady { call() } else { waitingForDart.append(call) }
  }

  private func emit(_ method: String, _ arguments: Any?) {
    whenDartReady { self.channel?.invokeMethod(method, arguments: arguments) }
  }

  /// Abruf anstoßen (PLAN D10: Menü geöffnet, Rechner aufgewacht, Menüpunkt „Jetzt abrufen").
  func syncNow() {
    emit("backgroundSync", nil)
  }

  /// Rechner ist aufgewacht: Adressen können sich geändert haben, Wartendes liegt bereit.
  func wokeUp() {
    emit("networkChanged", nil)
    syncNow()
  }

  /// Dateien aus Drop, „Öffnen mit", Dienste-Menü oder Auswahl: erst in den eigenen
  /// Zwischenordner kopieren, dann melden.
  /// WHY kopieren: Dart löscht die gemeldete Datei nach dem Einreihen – das Original des
  /// Nutzers darf das nie sein.
  func share(urls: [URL]) {
    io.async {
      let files = urls.compactMap(self.storage.copyIn)
      DispatchQueue.main.async {
        self.emit("intent", ["type": "share", "files": files] as [String: Any])
      }
    }
  }

  func share(text: String) {
    emit("intent", ["type": "share", "text": text])
  }

  /// Tastenkürzel oder Menüpunkt „Zwischenablage senden" (PLAN D28).
  func sendClipboard() {
    emit("intent", ["type": "clipboard"])
  }

  /// Menüpunkt „Datei senden".
  func pickAndShare() {
    pickFiles { urls in
      if let urls = urls {
        self.share(urls: urls)
      }
    }
  }

  private func noticeTapped(action: String, itemId: String?) {
    // „Kopieren" braucht kein Fenster; alles andere zeigt die App.
    if action != "copy" {
      showWindow(forSend: false)
    }
    var intent: [String: Any] = ["type": "notice", "action": action]
    if let itemId = itemId {
      intent["itemId"] = itemId
    }
    emit("intent", intent)
  }

  // MARK: - Fenster

  /// [forSend]: Dart braucht das Fenster nur für die Empfängerliste.
  func showWindow(forSend: Bool) {
    guard let window = (NSApp.delegate as? AppDelegate)?.mainFlutterWindow else {
      return
    }
    hideAfterSend = forSend && (!NSApp.isActive || !window.isVisible)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  private func moveToBack() {
    if hideAfterSend {
      hideAfterSend = false
      NSApp.hide(nil)
    }
  }

  // MARK: - Dart → macOS

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "ready":
      reply(result) {
        try self.configure(args)
        self.dartReady = true
        let waiting = self.waitingForDart
        self.waitingForDart = []
        waiting.forEach { $0() }
        return nil
      }
    case "dirs":
      reply(result) { ["files": try self.storage.filesDir().path, "cache": try self.storage.cacheDir().path] }
    case "deviceName":
      reply(result) { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }
    case "secretRead":
      onIo(result) { try self.secrets.read(try need(args, "key")) }
    case "secretWrite":
      onIo(result) {
        try self.secrets.write(try need(args, "key"), value: try need(args, "value"))
        return nil
      }
    case "secretDelete":
      onIo(result) {
        try self.secrets.delete(try need(args, "key"))
        return nil
      }
    case "saveFile":
      onIo(result) {
        try self.storage.save(
          path: try need(args, "path"),
          name: try need(args, "name"),
          target: try need(args, "target"),
          folder: args["folder"] as? String)
        return nil
      }
    case "setClipboardText":
      reply(result) {
        self.clipboard.setText(try need(args, "text"))
        return nil
      }
    case "setClipboardImage":
      reply(result) {
        try self.clipboard.setImage(path: try need(args, "path"))
        return nil
      }
    case "scheduleClipboardClear":
      reply(result) {
        let ms: NSNumber = try need(args, "ms")
        self.clipboard.scheduleClear(after: ms.doubleValue / 1000)
        return nil
      }
    case "readClipboard":
      // Lesen auf dem Haupt-Thread, Schreiben der Kopie auf dem Datei-Thread.
      let content = clipboard.read()
      onIo(result) { try self.clipboard.export(content) }
    case "showNotice":
      reply(result) {
        self.notices.show(
          key: try need(args, "key"),
          title: try need(args, "title"),
          text: try need(args, "text"),
          action: try need(args, "action"),
          itemId: args["itemId"] as? String)
        return nil
      }
    case "cancelNotice":
      reply(result) {
        self.notices.cancel(key: try need(args, "key"))
        return nil
      }
    case "requestNotifications":
      reply(result) {
        self.notices.requestPermission()
        return nil
      }
    case "network":
      reply(result) { self.network.facts() }
    case "wifiNameAllow":
      reply(result) { self.network.allowWifiName() }
    case "locationSettings", "permissionSettings":
      // WHY dieselbe Seite: auf dem Mac stehen Standort an/aus und die Freigabe je App zusammen.
      reply(result) {
        self.network.openLocationSettings()
        return nil
      }
    case "applyBackground", "syncSoon", "setShareTargets":
      // WHY nichts zu tun: auf dem Mac läuft die App weiter, solange sie nicht beendet wird;
      // Dart hält den Abruf-Takt selbst (PLAN D10, D27).  Ziele im Teilen-Dialog gibt es nur
      // auf Android (PLAN D34).
      result(nil)
    case "pickFiles":
      pickFiles { urls in
        guard let urls = urls else {
          result(nil)
          return
        }
        self.onIo(result) { urls.compactMap(self.storage.copyIn) }
      }
    case "pickFolder":
      pickFolder(initial: args["initial"] as? String) { url in
        guard let url = url else {
          result(nil)
          return
        }
        self.reply(result) { try self.storage.adoptFolder(url) }
      }
    case "moveToBack":
      reply(result) {
        self.moveToBack()
        return nil
      }
    case "showWindow":
      reply(result) {
        self.showWindow(forSend: true)
        return nil
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Menü in der Menüleiste und Tastenkürzel einrichten – Texte und Tasten kommen aus Dart.
  private func configure(_ args: [String: Any]) throws {
    let menu: [String: String] = try need(args, "menu")
    statusMenu.install(
      labels: StatusMenu.Labels(
        open: try need(menu, "open"),
        sendClipboard: try need(menu, "sendClipboard"),
        sendFile: try need(menu, "sendFile"),
        syncNow: try need(menu, "syncNow"),
        quit: try need(menu, "quit")))
    let keys: [String: Any] = try need(args, "hotkey")
    let keyCode: NSNumber = try need(keys, "keyCode")
    hotkey.register(
      keyCode: keyCode.uint32Value,
      command: try need(keys, "command"),
      option: try need(keys, "option"),
      control: try need(keys, "control"),
      shift: try need(keys, "shift")
    ) { [weak self] in self?.sendClipboard() }
  }

  /// Führt [body] sofort aus und meldet Ergebnis oder Fehler an Dart.
  private func reply(_ result: @escaping FlutterResult, _ body: () throws -> Any?) {
    do {
      result(try body())
    } catch {
      result(FlutterError(code: "failed", message: "\(error)", details: nil))
    }
  }

  /// Wie [reply], aber auf dem Datei-Thread; die Antwort geht auf dem Haupt-Thread zurück.
  private func onIo(_ result: @escaping FlutterResult, _ body: @escaping () throws -> Any?) {
    io.async {
      let outcome = Result { try body() }
      DispatchQueue.main.async {
        switch outcome {
        case .success(let value):
          result(value)
        case .failure(let error):
          result(FlutterError(code: "failed", message: "\(error)", details: nil))
        }
      }
    }
  }

  // MARK: - Auswahl-Dialoge des Systems

  private func pickFiles(_ done: @escaping ([URL]?) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = true
    run(panel) { done($0 ? panel.urls : nil) }
  }

  /// [initial]: Kennung des zuletzt gewählten Ordners; dort startet die Auswahl, wenn es ihn
  /// noch gibt.
  private func pickFolder(initial: String?, _ done: @escaping (URL?) -> Void) {
    let panel = NSOpenPanel()
    if let initial = initial {
      panel.directoryURL = storage.folderUrl(initial)
    }
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    run(panel) { done($0 ? panel.url : nil) }
  }

  /// WHY Blatt am Hauptfenster statt freiem Dialog (`begin`): der freie Dialog konnte hinter
  /// Fenstern oder auf einem anderen Schreibtisch liegen; der Knopf wirkte dann wie ohne Wirkung.
  /// WHY Fenster vorher zeigen: an einem verborgenen Fenster hinge das Blatt unsichtbar.
  private func run(_ panel: NSOpenPanel, _ done: @escaping (Bool) -> Void) {
    guard let window = (NSApp.delegate as? AppDelegate)?.mainFlutterWindow else {
      done(false)
      return
    }
    if window.isMiniaturized {
      window.deminiaturize(nil)
    }
    showWindow(forSend: false)
    panel.beginSheetModal(for: window) { response in
      // WHY später: auf macOS 26 kommt der Rückruf, bevor das Blatt ganz abgebaut ist.
      DispatchQueue.main.async { done(response == .OK) }
    }
  }
}

/// Pflicht-Argument eines Auftrags.  Fehlt es oder hat es den falschen Typ → Fehler (fail fast).
func need<T>(_ args: [String: Any], _ name: String) throws -> T {
  guard let value = args[name] as? T else {
    throw BridgeError("Argument \"\(name)\" fehlt oder hat den falschen Typ")
  }
  return value
}
