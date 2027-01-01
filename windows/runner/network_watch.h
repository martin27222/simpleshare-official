// WHAT: Netz-Fakten für Dart: eigene IPv4-Adressen mit Art der Schnittstelle und Präfix, volumenbegrenzt ja/nein (PLAN D26, R11), bei WLAN Name + Sicherung (D27).  Meldet jede Änderung der Adressen.
// WHY: nur Rohwerte: welche Adresse und welches WLAN zählt, entscheidet Dart (`lib/platform/wifi_report.dart`, `lib/app/network.dart`).
#ifndef RUNNER_NETWORK_WATCH_H_
#define RUNNER_NETWORK_WATCH_H_

// WHY Reihenfolge: `iphlpapi.h` bringt `MIB_IF_ROW2` & Co. nur nach `ws2ipdef.h` mit.
#include <winsock2.h>
#include <ws2ipdef.h>
#include <windows.h>
#include <iphlpapi.h>

#include <flutter/encodable_value.h>

class NetworkWatch {
 public:
  /// [window] bekommt `kNetworkChanged` (`messages.h`) bei jeder Änderung der Adressen.
  explicit NetworkWatch(HWND window);
  ~NetworkWatch();
  NetworkWatch(const NetworkWatch&) = delete;
  NetworkWatch& operator=(const NetworkWatch&) = delete;

  /// `{interfaces: [{ip, transport, prefix, ssid…}], metered}`.
  flutter::EncodableValue facts() const;

 private:
  HWND window_;
  HANDLE notification_ = nullptr;
  HANDLE wlan_ = nullptr;
};

#endif  // RUNNER_NETWORK_WATCH_H_
