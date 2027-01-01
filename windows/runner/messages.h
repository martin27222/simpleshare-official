// WHAT: Eigene Fenster-Nachrichten und Zeitgeber der Windows-App (alle an das Hauptfenster).
// WHY: an EINER Stelle, damit sich zwei Module nie dieselbe Nummer nehmen.
#ifndef RUNNER_MESSAGES_H_
#define RUNNER_MESSAGES_H_

#include <windows.h>

/// Ergebnis eines Auftrags vom Datei-Thread (`io.h`); `lParam` = Zeiger auf das Ergebnis.
constexpr UINT kIoDone = WM_APP + 1;
/// Netz geändert (`network_watch.h`), kommt von einem Thread des Systems.
constexpr UINT kNetworkChanged = WM_APP + 2;
/// Ereignis des Leistensymbols (`tray.h`).
constexpr UINT kTrayEvent = WM_APP + 3;
/// „Beenden" aus dem Menü der Leiste, erst nach dessen Ende ausgeführt (`bridge.cpp`).
constexpr UINT kQuitApp = WM_APP + 4;
/// Zeitgeber „Zwischenablage leeren" (`clipboard.h`).
constexpr UINT_PTR kClipboardTimer = 1;
/// Kennung in `COPYDATASTRUCT::dwData` für weitergereichte Aufrufe (`forward.h`).
constexpr ULONG_PTR kForwardTag = 0x53534657;  // "SSFW"

#endif  // RUNNER_MESSAGES_H_
