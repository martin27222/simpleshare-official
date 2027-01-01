// WHAT: Umsetzung von `network_watch.h`: Adressen über `GetAdaptersAddresses`, Kosten über die Netzwerkliste (COM), Änderungen über `NotifyUnicastIpAddressChange`.
// WHY: Zweck und Grenzen stehen einmal in `network_watch.h`; WLAN in `wifi_info.h`.
#include "runner/network_watch.h"

#include <objbase.h>
#include <netlistmgr.h>
#include <wlanapi.h>
#include <ws2tcpip.h>

#include <string>
#include <vector>

#include "runner/messages.h"
#include "runner/wifi_info.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

/// Echte Netzwerkkarte (nicht Hyper-V/WSL-Switch, VM-Brücke, Wi-Fi Direct, Hotspot des Rechners).
bool hardware(const IP_ADAPTER_ADDRESSES& adapter) {
  MIB_IF_ROW2 row{};
  row.InterfaceLuid = adapter.Luid;
  return GetIfEntry2(&row) == NO_ERROR && row.InterfaceAndOperStatusFlags.HardwareInterface;
}

/// Art der Schnittstelle aus `IfType` (ipifcons.h).  WHY `hardware`: virtuelle Karten melden sich
/// oft als Ethernet; Dart erlaubt den Direktweg nur über echtes WLAN/Ethernet (wie Linux, D26).
std::string transport(const IP_ADAPTER_ADDRESSES& adapter) {
  switch (adapter.IfType) {
    case IF_TYPE_IEEE80211:
      return hardware(adapter) ? "wifi" : "other";
    case IF_TYPE_ETHERNET_CSMACD:
      return hardware(adapter) ? "ethernet" : "other";
    case IF_TYPE_WWANPP:
    case IF_TYPE_WWANPP2:
      return "cellular";
    // WHY virtuell = VPN: Tailscale (Wintun) und andere Tunnel melden sich so.
    case IF_TYPE_PROP_VIRTUAL:
    case IF_TYPE_TUNNEL:
    case IF_TYPE_PPP:
      return "vpn";
    default:
      return "other";
  }
}

std::vector<char> adapters() {
  ULONG size = 16 * 1024;
  std::vector<char> buffer;
  ULONG status = ERROR_BUFFER_OVERFLOW;
  // WHY Schleife: zwischen Größe und Abruf kann eine Schnittstelle hinzukommen.
  for (int attempt = 0; attempt < 3 && status == ERROR_BUFFER_OVERFLOW; attempt++) {
    buffer.resize(size);
    status = GetAdaptersAddresses(
        AF_INET, GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER,
        nullptr, reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data()), &size);
  }
  if (status != NO_ERROR) {
    buffer.clear();
  }
  return buffer;
}

EncodableMap interface_entry(const IP_ADAPTER_ADDRESSES& adapter,
                             const IP_ADAPTER_UNICAST_ADDRESS& address, HANDLE wlan) {
  char ip[INET_ADDRSTRLEN] = {};
  const auto* v4 = reinterpret_cast<const sockaddr_in*>(address.Address.lpSockaddr);
  inet_ntop(AF_INET, &v4->sin_addr, ip, sizeof ip);
  const std::string kind = transport(adapter);
  EncodableMap entry{{EncodableValue("ip"), EncodableValue(std::string(ip))},
                     {EncodableValue("transport"), EncodableValue(kind)},
                     {EncodableValue("prefix"),
                      EncodableValue(static_cast<int32_t>(address.OnLinkPrefixLength))}};
  // WHY nur bei WLAN: Dart liest Name + Sicherung genau für die Art „wifi".
  if (kind == "wifi") {
    wifi_info(wlan, adapter.AdapterName, entry);
  }
  return entry;
}

/// WHY `false` bei unbekannten Kosten: wie unter Linux (GNetworkMonitor) gilt ein Netz ohne
/// Angabe als unbegrenzt; Windows meldet Kosten nur, wenn der Nutzer oder Anbieter sie setzt.
bool metered() {
  INetworkCostManager* costs = nullptr;
  if (FAILED(CoCreateInstance(__uuidof(NetworkListManager), nullptr, CLSCTX_ALL,
                              __uuidof(INetworkCostManager), reinterpret_cast<void**>(&costs)))) {
    return false;
  }
  DWORD cost = NLM_CONNECTION_COST_UNKNOWN;
  const bool known = SUCCEEDED(costs->GetCost(&cost, nullptr));
  costs->Release();
  return known && (cost & (NLM_CONNECTION_COST_FIXED | NLM_CONNECTION_COST_VARIABLE)) != 0;
}

void CALLBACK changed(PVOID window, PMIB_UNICASTIPADDRESS_ROW, MIB_NOTIFICATION_TYPE) {
  // Läuft auf einem Thread des Systems → nur an das Fenster weiterreichen.
  PostMessageW(static_cast<HWND>(window), kNetworkChanged, 0, 0);
}

}  // namespace

NetworkWatch::NetworkWatch(HWND window) : window_(window) {
  NotifyUnicastIpAddressChange(AF_INET, changed, window_, FALSE, &notification_);
  DWORD version = 0;
  // WHY ohne Fehler weiter: ohne WLAN-Dienst (Rechner ohne WLAN) gibt es nur kein WLAN.
  if (WlanOpenHandle(2, nullptr, &version, &wlan_) != ERROR_SUCCESS) {
    wlan_ = nullptr;
  }
}

NetworkWatch::~NetworkWatch() {
  if (notification_ != nullptr) {
    CancelMibChangeNotify2(notification_);
  }
  if (wlan_ != nullptr) {
    WlanCloseHandle(wlan_, nullptr);
  }
}

EncodableValue NetworkWatch::facts() const {
  EncodableList interfaces;
  std::vector<char> buffer = adapters();
  for (auto* adapter = buffer.empty() ? nullptr
                                      : reinterpret_cast<IP_ADAPTER_ADDRESSES*>(buffer.data());
       adapter != nullptr; adapter = adapter->Next) {
    if (adapter->OperStatus != IfOperStatusUp || adapter->IfType == IF_TYPE_SOFTWARE_LOOPBACK) {
      continue;
    }
    for (auto* address = adapter->FirstUnicastAddress; address != nullptr;
         address = address->Next) {
      interfaces.push_back(EncodableValue(interface_entry(*adapter, *address, wlan_)));
    }
  }
  return EncodableValue(EncodableMap{{EncodableValue("interfaces"), EncodableValue(interfaces)},
                                     {EncodableValue("metered"), EncodableValue(metered())}});
}
