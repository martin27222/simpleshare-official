// WHAT: Symbol in der Menüleiste mit den wichtigsten Befehlen (PLAN D15).
// WHY: Texte von außen: alle Texte der Oberfläche stehen in `lib/l10n/strings.dart`.
import Cocoa

final class StatusMenu: NSObject, NSMenuDelegate {
  struct Labels {
    let open: String
    let sendClipboard: String
    let sendFile: String
    let syncNow: String
    let quit: String
  }

  private var item: NSStatusItem?

  func install(labels: Labels) {
    let item = self.item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    self.item = item
    let image = NSImage(
      systemSymbolName: "arrow.left.arrow.right.circle", accessibilityDescription: "SimpleShare")
    image?.isTemplate = true
    item.button?.image = image
    let menu = NSMenu()
    menu.delegate = self
    menu.addItem(entry(labels.open, #selector(open)))
    menu.addItem(.separator())
    menu.addItem(entry(labels.sendClipboard, #selector(sendClipboard)))
    menu.addItem(entry(labels.sendFile, #selector(sendFile)))
    menu.addItem(entry(labels.syncNow, #selector(syncNow)))
    menu.addItem(.separator())
    menu.addItem(entry(labels.quit, #selector(quit)))
    item.menu = menu
  }

  private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
    let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
    entry.target = self
    return entry
  }

  /// Menü geöffnet → abrufen (PLAN D10).
  func menuWillOpen(_ menu: NSMenu) {
    Bridge.shared.syncNow()
  }

  @objc private func open() {
    Bridge.shared.showWindow(forSend: false)
  }

  @objc private func sendClipboard() {
    Bridge.shared.sendClipboard()
  }

  @objc private func sendFile() {
    Bridge.shared.pickAndShare()
  }

  @objc private func syncNow() {
    Bridge.shared.syncNow()
  }

  @objc private func quit() {
    NSApp.terminate(nil)
  }
}
