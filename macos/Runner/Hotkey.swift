// WHAT: Systemweites Tastenkürzel „Zwischenablage senden" (PLAN D28): sendet sofort, ohne Fenster.
// WHY: die alte Carbon-Schnittstelle: sie ist die einzige, die ohne die Berechtigung „Bedienungshilfen" auskommt und in der Sandbox erlaubt ist.
import Carbon.HIToolbox
import Foundation

final class Hotkey {
  // WHY statisch: der Rückruf des Systems ist eine C-Funktion und kann nichts mitführen.
  private static var onPressed: (() -> Void)?

  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?

  /// Ersetzt ein früheres Kürzel.  Ist die Kombination schon vergeben, bleibt die App ohne Kürzel
  /// (Menüpunkt in der Menüleiste geht weiter).
  func register(
    keyCode: UInt32, command: Bool, option: Bool, control: Bool, shift: Bool,
    onPressed: @escaping () -> Void
  ) {
    unregister()
    Hotkey.onPressed = onPressed
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    _ = InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        DispatchQueue.main.async { Hotkey.onPressed?() }
        return noErr
      }, 1, &spec, nil, &handler)
    let modifiers =
      (command ? cmdKey : 0) | (option ? optionKey : 0) | (control ? controlKey : 0)
      | (shift ? shiftKey : 0)
    // Kennung „SSHR", frei gewählt.
    let id = EventHotKeyID(signature: OSType(0x5353_4852), id: 1)
    let status = RegisterEventHotKey(
      keyCode, UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
    if status != noErr {
      #if DEBUG
        NSLog("SimpleShare: Tastenkürzel nicht registriert (Status %d)", status)
      #endif
    }
  }

  private func unregister() {
    if let hotKey = hotKey {
      UnregisterEventHotKey(hotKey)
    }
    if let handler = handler {
      RemoveEventHandler(handler)
    }
    hotKey = nil
    handler = nil
  }
}
