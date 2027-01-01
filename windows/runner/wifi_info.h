// WHAT: Name + Sicherung des WLANs einer Schnittstelle über die Native-WLAN-API für PLAN D27.
// WHY: Windows 11 (24H2+) gibt den Namen nur mit Standort-Freigabe heraus; fehlt sie, meldet der Eintrag `wifiUnreadable: locationOff` und Dart bietet die Einstellung an.
#ifndef RUNNER_WIFI_INFO_H_
#define RUNNER_WIFI_INFO_H_

#include <windows.h>

#include <flutter/encodable_value.h>

/// Ergänzt [entry] um `ssid`, `wifiAuth` (`DOT11_AUTH_ALGORITHM`), `wifiEncrypted` oder um
/// `wifiUnreadable`.  [wlan]: Griff aus `WlanOpenHandle` oder `nullptr`.  [adapter_name]: GUID
/// der Schnittstelle aus `IP_ADAPTER_ADDRESSES::AdapterName`.
void wifi_info(HANDLE wlan, const char* adapter_name, flutter::EncodableMap& entry);

#endif  // RUNNER_WIFI_INFO_H_
