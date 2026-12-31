// WHAT: Das eine Fenster der App: startet Dart, verbindet die Brücke und nimmt gedroppte Dateien an.
// WHY: ein Fenster mit einer Brücke; Drop liefert nur Kopien an Dart, nie Originale.
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSDraggingDestination {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // WHY: das Fenster wird nur verborgen; Dart (Empfang, Abruf) läuft darin weiter.
    self.isReleasedWhenClosed = false

    RegisterGeneratedPlugins(registry: flutterViewController)
    Bridge.shared.attach(messenger: flutterViewController.engine.binaryMessenger)
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
  }

  // MARK: - Drop auf das Fenster (PLAN D15)

  private func droppedFiles(_ sender: NSDraggingInfo) -> [URL] {
    sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    return droppedFiles(sender).isEmpty ? [] : .copy
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let urls = droppedFiles(sender)
    if urls.isEmpty {
      return false
    }
    Bridge.shared.share(urls: urls)
    return true
  }
}
