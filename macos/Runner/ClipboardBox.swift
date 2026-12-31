// WHAT: Zwischenablage lesen, setzen und nach Frist leeren (PLAN D12, D14, D28, D29).
// WHY: nur die native Seite kommt an die Zwischenablage; Dart entscheidet, was gesendet und wann geleert wird.
import Cocoa

final class ClipboardBox {
  /// Was beim Lesen gefunden wurde; die Kopie für Dart entsteht erst in [export].
  enum Content {
    case nothing
    case text(String)
    case files([URL])
    case png(Data)
  }

  private let storage: Storage
  private let board = NSPasteboard.general
  private var ownChange: Int?
  private var clearTimer: Timer?

  init(storage: Storage) {
    self.storage = storage
  }

  func setText(_ text: String) {
    board.clearContents()
    board.setString(text, forType: .string)
    ownChange = board.changeCount
  }

  /// macOS hält eine eigene Kopie; die Datei darf danach gelöscht werden.
  func setImage(path: String) throws {
    guard let image = NSImage(contentsOfFile: path) else {
      throw BridgeError("Bild nicht lesbar")
    }
    board.clearContents()
    guard board.writeObjects([image]) else {
      throw BridgeError("Bild nicht in die Zwischenablage gelegt")
    }
    ownChange = board.changeCount
  }

  /// Leert nach [seconds] – aber nur, wenn noch der eigene Inhalt darin liegt.
  /// WHY prüfen: hat der Nutzer inzwischen etwas anderes kopiert, bleibt das unangetastet
  /// (Android kann das nicht prüfen, PLAN D29).  Ein neuer Auftrag ersetzt den alten.
  func scheduleClear(after seconds: TimeInterval) {
    clearTimer?.invalidate()
    clearTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
      guard let self = self, self.board.changeCount == self.ownChange else {
        return
      }
      self.board.clearContents()
      self.ownChange = nil
    }
  }

  /// Liest, was die Quelle an erster Stelle anbietet: Dateien, Text oder Bild.
  /// WHY die Reihenfolge der Quelle: viele Programme legen Text UND Bild ab; welches gemeint
  /// ist, weiß nur die Quelle.
  func read() -> Content {
    for type in board.types ?? [] {
      switch type {
      case .fileURL:
        let urls =
          board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
          as? [URL] ?? []
        if !urls.isEmpty {
          return .files(urls)
        }
      case .string:
        if let text = board.string(forType: .string), !text.isEmpty {
          return .text(text)
        }
      case .png:
        if let data = board.data(forType: .png) {
          return .png(data)
        }
      case .tiff:
        if let data = board.data(forType: .tiff), let png = ClipboardBox.png(fromTiff: data) {
          return .png(png)
        }
      default:
        continue
      }
    }
    return .nothing
  }

  private static func png(fromTiff data: Data) -> Data? {
    NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
  }

  /// Form für Dart: `{text}` oder `{files}`; `nil` = leer.
  func export(_ content: Content) throws -> Any? {
    switch content {
    case .nothing:
      return nil
    case .text(let text):
      return ["text": text]
    case .files(let urls):
      return ["files": urls.compactMap(storage.copyIn)]
    case .png(let data):
      return ["files": [try storage.writeIncoming(data, name: "image.png", mime: "image/png")]]
    }
  }
}
