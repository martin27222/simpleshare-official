// WHAT: Genau EIN laufender Prozess je Nutzer: ein weiterer Aufruf (Dateien, `--send-clipboard`) reicht seinen Auftrag per `WM_COPYDATA` an das Fenster des laufenden weiter und endet.
// WHY: eine Instanz: genau ein Sync je Gerät (PLAN Architektur); ein Fenster, ein offener Port.  Wie `linux/runner/my_application.cc`.
#ifndef RUNNER_FORWARD_H_
#define RUNNER_FORWARD_H_

#include <windows.h>

#include <string>
#include <vector>

/// Auftrag eines Aufrufs.
struct Launch {
  bool send_clipboard = false;
  /// Absolute Pfade (relativ zum Ordner des Aufrufers aufgelöst).
  std::vector<std::wstring> paths;
};

/// Name der Fensterklasse des Hauptfensters (zum Finden durch einen zweiten Prozess).
extern const wchar_t kMainWindowClass[];

/// Auftrag aus der Befehlszeile dieses Prozesses.
Launch launch_from_command_line();
/// `true`: ein anderer Prozess läuft schon und hat [launch] bekommen → dieser endet.
/// Hält sonst die Sperre bis zum Ende des Prozesses.
bool forward_to_running(const Launch& launch);
/// Liest einen weitergereichten Auftrag (`WM_COPYDATA`); `false`, wenn er nicht von uns ist.
bool read_forwarded(const COPYDATASTRUCT& data, Launch& launch);

#endif  // RUNNER_FORWARD_H_
