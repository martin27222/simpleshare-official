// WHAT: Umsetzung von `network_watch.h`: Netz-Fakten für Dart (Adressen, Art der Schnittstelle, WLAN).
// WHY: Zweck und Grenzen stehen einmal in `network_watch.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/network_watch.h"

#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>

#include <set>

#include "runner/wifi_info.h"

namespace {

std::string sys(const std::string& name, const char* entry) {
  return "/sys/class/net/" + name + "/" + entry;
}

bool exists(const std::string& path) {
  return g_file_test(path.c_str(), G_FILE_TEST_EXISTS);
}

/// Treiber von USB-Modems und Handy-Tethering (PLAN D26: nie ein Port).  Auch manche
/// USB-Netzwerkadapter nutzen `cdc_ether` → bekommen dann ebenfalls keinen Port (sichere Seite).
bool modem_driver(const std::string& name) {
  static const std::set<std::string> drivers = {"rndis_host", "cdc_ether", "cdc_ncm", "cdc_eem",
                                                "cdc_mbim",   "qmi_wwan",  "ipheth"};
  g_autofree gchar* link = g_file_read_link(sys(name, "device/driver").c_str(), nullptr);
  if (link == nullptr) {
    return false;
  }
  g_autofree gchar* driver = g_path_get_basename(link);
  return drivers.count(driver) > 0;
}

/// Hardware-Typ laut Kernel (1 = Ethernet-artig; WLAN meldet ebenfalls 1).
int arp_type(const std::string& name) {
  g_autofree gchar* text = nullptr;
  if (!g_file_get_contents(sys(name, "type").c_str(), &text, nullptr, nullptr)) {
    return -1;
  }
  return static_cast<int>(g_ascii_strtoll(text, nullptr, 10));
}

/// Eigene IPv4-Schnittstellen (Name, Adresse), aktiv und ohne Loopback.
template <typename F>
void each_ipv4(F visit) {
  struct ifaddrs* list = nullptr;
  if (getifaddrs(&list) != 0) {
    return;
  }
  for (struct ifaddrs* entry = list; entry != nullptr; entry = entry->ifa_next) {
    if (entry->ifa_addr == nullptr || entry->ifa_addr->sa_family != AF_INET ||
        (entry->ifa_flags & IFF_UP) == 0 || (entry->ifa_flags & IFF_LOOPBACK) != 0) {
      continue;
    }
    char ip[INET_ADDRSTRLEN];
    const auto* address = reinterpret_cast<const struct sockaddr_in*>(entry->ifa_addr);
    if (inet_ntop(AF_INET, &address->sin_addr, ip, sizeof ip) == nullptr) {
      continue;
    }
    visit(std::string(entry->ifa_name), std::string(ip));
  }
  freeifaddrs(list);
}

}  // namespace

NetworkWatch::NetworkWatch(std::function<void()> on_change)
    : on_change_(std::move(on_change)), monitor_(g_network_monitor_get_default()) {
  handler_ = g_signal_connect(monitor_, "network-changed", G_CALLBACK(changed), this);
  g_autoptr(GError) error = nullptr;
  bus_ = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, &error);
  if (bus_ == nullptr) {
    g_warning("Kein System-Bus, WLAN-Name nicht lesbar: %s", error->message);
  }
  // WHY eigene Meldung: ein Wechsel des WLANs bei gleicher Adresse meldet GNetworkMonitor nicht;
  // der Port darf dann nicht im alten Vertrauen offen bleiben (PLAN D27).
  if (bus_ != nullptr) {
    wifi_signal_ = g_dbus_connection_signal_subscribe(
        bus_, "org.freedesktop.NetworkManager", "org.freedesktop.DBus.Properties",
        "PropertiesChanged", nullptr, "org.freedesktop.NetworkManager.Device.Wireless",
        G_DBUS_SIGNAL_FLAGS_NONE, wifi_changed, this, nullptr);
  }
}

NetworkWatch::~NetworkWatch() {
  if (wifi_signal_ != 0) {
    g_dbus_connection_signal_unsubscribe(bus_, wifi_signal_);
  }
  g_signal_handler_disconnect(monitor_, handler_);
  g_clear_object(&bus_);
}

void NetworkWatch::changed(GNetworkMonitor*, gboolean, gpointer self) {
  static_cast<NetworkWatch*>(self)->on_change_();
}

void NetworkWatch::wifi_changed(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                                const gchar*, GVariant* parameters, gpointer self) {
  // WHY nur der Zugangspunkt: NetworkManager meldet hier auch Bitrate und Scans im Sekundentakt;
  // jede Meldung kostete einen Abgleich mit blockierenden D-Bus-Aufrufen.
  if (!g_variant_is_of_type(parameters, G_VARIANT_TYPE("(sa{sv}as)"))) {
    return;
  }
  g_autoptr(GVariant) changed = g_variant_get_child_value(parameters, 1);
  g_autoptr(GVariant) access_point =
      g_variant_lookup_value(changed, "ActiveAccessPoint", G_VARIANT_TYPE_OBJECT_PATH);
  if (access_point != nullptr) {
    static_cast<NetworkWatch*>(self)->on_change_();
  }
}

/// Erlaubt-Liste wie im Kern: nur eindeutig Erkanntes bekommt eine Art, alles andere ist `other`.
/// - Tailscale: Tunnel (`tun_flags`) mit Namen `tailscale…` → `vpn`.
/// - Ohne Gerät dahinter (`device` fehlt) = virtuell (Docker, VM-Brücken, fremde VPNs) → `other`.
/// - Funk (`wireless`/`phy80211`) → `wifi`.
/// - USB-Modem/Tethering → `cellular`.
/// - Sonst Ethernet-artig → `ethernet`.
/// WHY Kernel-Angaben statt nur Namen: Namen wie `enx…` tragen auch USB-Modems.
std::string NetworkWatch::transport(const std::string& name) {
  if (g_str_has_prefix(name.c_str(), "tailscale") && exists(sys(name, "tun_flags"))) {
    return "vpn";
  }
  if (!exists(sys(name, "device"))) {
    return "other";
  }
  if (exists(sys(name, "wireless")) || exists(sys(name, "phy80211"))) {
    return "wifi";
  }
  if (modem_driver(name)) {
    return "cellular";
  }
  return arp_type(name) == 1 ? "ethernet" : "other";
}

FlValue* NetworkWatch::facts() const {
  FlValue* interfaces = fl_value_new_list();
  each_ipv4([&](const std::string& name, const std::string& ip) {
    const std::string kind = transport(name);
    FlValue* interface = fl_value_new_map();
    fl_value_set_string_take(interface, "ip", fl_value_new_string(ip.c_str()));
    fl_value_set_string_take(interface, "transport", fl_value_new_string(kind.c_str()));
    // WHY nur bei WLAN: Dart liest Name + Sicherung genau für die Art „wifi".
    if (kind == "wifi") {
      wifi_info(bus_, name, interface);
    }
    fl_value_append_take(interfaces, interface);
  });
  FlValue* facts = fl_value_new_map();
  fl_value_set_string_take(facts, "interfaces", interfaces);
  fl_value_set_string_take(facts, "metered",
                           fl_value_new_bool(g_network_monitor_get_network_metered(monitor_)));
  return facts;
}
