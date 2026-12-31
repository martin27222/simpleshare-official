// WHAT: Name + Sicherung des WLANs einer Schnittstelle über NetworkManager (D-Bus) für PLAN D27.
// WHY: NetworkManager: liest ohne Sonderrecht; fehlt er, meldet Dart „nicht lesbar" (Port zu).
#ifndef RUNNER_WIFI_INFO_H_
#define RUNNER_WIFI_INFO_H_

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>

#include <string>

/// Schreibt in [entry] entweder `ssid` + `wifiFlags`/`wifiWpaFlags`/`wifiRsnFlags` (Rohwerte, Dart
/// ordnet sie zu) oder `wifiUnreadable` = "unknown".  [bus] darf `nullptr` sein (kein System-Bus).
void wifi_info(GDBusConnection* bus, const std::string& interface, FlValue* entry);

#endif  // RUNNER_WIFI_INFO_H_
