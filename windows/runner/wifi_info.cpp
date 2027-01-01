// WHAT: Umsetzung von `wifi_info.h`: `WlanQueryInterface` mit `wlan_intf_opcode_current_connection`.
// WHY: Zweck und Grenzen stehen einmal in `wifi_info.h`.
#include "runner/wifi_info.h"

#include <objbase.h>
#include <wlanapi.h>

#include <cstdint>
#include <string>

#include "runner/text.h"

using flutter::EncodableValue;

namespace {

void unreadable(flutter::EncodableMap& entry, const char* reason) {
  entry[EncodableValue("wifiUnreadable")] = EncodableValue(std::string(reason));
}

bool interface_guid(const char* adapter_name, GUID& guid) {
  const std::wstring text = to_wide(adapter_name == nullptr ? "" : adapter_name);
  return !text.empty() && SUCCEEDED(CLSIDFromString(text.c_str(), &guid));
}

}  // namespace

void wifi_info(HANDLE wlan, const char* adapter_name, flutter::EncodableMap& entry) {
  GUID guid;
  if (wlan == nullptr || !interface_guid(adapter_name, guid)) {
    unreadable(entry, "unknown");
    return;
  }
  DWORD size = 0;
  WLAN_CONNECTION_ATTRIBUTES* connection = nullptr;
  const DWORD status =
      WlanQueryInterface(wlan, &guid, wlan_intf_opcode_current_connection, nullptr, &size,
                         reinterpret_cast<void**>(&connection), nullptr);
  if (status != ERROR_SUCCESS) {
    // ERROR_ACCESS_DENIED: Standort aus oder für Desktop-Apps gesperrt (Windows 11 24H2+).
    unreadable(entry, status == ERROR_ACCESS_DENIED ? "locationOff" : "unknown");
    return;
  }
  const DOT11_SSID& ssid = connection->wlanAssociationAttributes.dot11Ssid;
  const std::string name(reinterpret_cast<const char*>(ssid.ucSSID),
                         ssid.uSSIDLength <= DOT11_SSID_MAX_LENGTH ? ssid.uSSIDLength : 0);
  // WHY prüfen: ein Name aus Bytes, die kein UTF-8 sind, bräche den Kanal (Dart: FormatException).
  if (connection->isState != wlan_interface_state_connected || !valid_utf8(name)) {
    unreadable(entry, "unknown");
  } else {
    entry[EncodableValue("ssid")] = EncodableValue(name);
    entry[EncodableValue("wifiAuth")] = EncodableValue(
        static_cast<int64_t>(
        static_cast<uint32_t>(connection->wlanSecurityAttributes.dot11AuthAlgorithm)));
    entry[EncodableValue("wifiEncrypted")] =
        EncodableValue(connection->wlanSecurityAttributes.bSecurityEnabled != FALSE);
  }
  WlanFreeMemory(connection);
}
