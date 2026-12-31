// WHAT: Umsetzung von `wifi_info.h`: Name + Sicherung des WLANs über NetworkManager.
// WHY: Zweck und Grenzen stehen einmal in `wifi_info.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/wifi_info.h"

#include <cstdint>
#include <optional>

namespace {

constexpr char kService[] = "org.freedesktop.NetworkManager";
constexpr char kRoot[] = "/org/freedesktop/NetworkManager";
constexpr char kProps[] = "org.freedesktop.DBus.Properties";
// WHY kurz: läuft auf dem Haupt-Thread; ein hängender NetworkManager darf die App nicht bremsen.
constexpr int kTimeoutMs = 500;

struct Ap {
  std::string ssid;
  uint32_t flags;
  uint32_t wpa;
  uint32_t rsn;
};

/// Ein D-Bus-Aufruf; `nullptr` bei Fehler (kein NetworkManager, keine Antwort, falscher Typ).
GVariant* call(GDBusConnection* bus, const char* path, const char* interface, const char* method,
               GVariant* params, const char* reply) {
  g_autoptr(GError) error = nullptr;
  GVariant* result = g_dbus_connection_call_sync(bus, kService, path, interface, method, params,
                                                 G_VARIANT_TYPE(reply), G_DBUS_CALL_FLAGS_NONE,
                                                 kTimeoutMs, nullptr, &error);
  if (result == nullptr) {
    g_debug("NetworkManager %s: %s", method, error->message);
  }
  return result;
}

/// Eigenschaft [name] von [interface] am Objekt [path]; `nullptr` bei Fehler.
GVariant* property(GDBusConnection* bus, const char* path, const char* interface,
                   const char* name) {
  g_autoptr(GVariant) reply =
      call(bus, path, kProps, "Get", g_variant_new("(ss)", interface, name), "(v)");
  if (reply == nullptr) {
    return nullptr;
  }
  GVariant* value = nullptr;
  g_variant_get(reply, "(v)", &value);
  return value;
}

std::optional<uint32_t> uint_property(GDBusConnection* bus, const char* path, const char* name) {
  g_autoptr(GVariant) value =
      property(bus, path, "org.freedesktop.NetworkManager.AccessPoint", name);
  if (value == nullptr || !g_variant_is_of_type(value, G_VARIANT_TYPE_UINT32)) {
    return std::nullopt;
  }
  return g_variant_get_uint32(value);
}

/// Aktiver Zugangspunkt der Schnittstelle; leer = nicht lesbar.
std::optional<Ap> active_ap(GDBusConnection* bus, const std::string& interface) {
  if (bus == nullptr) {
    return std::nullopt;
  }
  g_autoptr(GVariant) device = call(bus, kRoot, "org.freedesktop.NetworkManager",
                                    "GetDeviceByIpIface", g_variant_new("(s)", interface.c_str()),
                                    "(o)");
  if (device == nullptr) {
    return std::nullopt;
  }
  const gchar* device_path = nullptr;
  g_variant_get(device, "(&o)", &device_path);
  g_autoptr(GVariant) ap_value = property(
      bus, device_path, "org.freedesktop.NetworkManager.Device.Wireless", "ActiveAccessPoint");
  if (ap_value == nullptr || !g_variant_is_of_type(ap_value, G_VARIANT_TYPE_OBJECT_PATH)) {
    return std::nullopt;
  }
  const gchar* ap_path = g_variant_get_string(ap_value, nullptr);
  if (g_strcmp0(ap_path, "/") == 0) {
    return std::nullopt;
  }
  g_autoptr(GVariant) ssid_value =
      property(bus, ap_path, "org.freedesktop.NetworkManager.AccessPoint", "Ssid");
  if (ssid_value == nullptr || !g_variant_is_of_type(ssid_value, G_VARIANT_TYPE_BYTESTRING)) {
    return std::nullopt;
  }
  gsize length = 0;
  const auto* bytes =
      static_cast<const gchar*>(g_variant_get_fixed_array(ssid_value, &length, sizeof(guchar)));
  // WHY nur UTF-8: Dart vergleicht Text; ein anderer Name ließe sich nie von Hand eintragen.
  if (bytes == nullptr || length == 0 || !g_utf8_validate(bytes, static_cast<gssize>(length), nullptr)) {
    return std::nullopt;
  }
  std::optional<uint32_t> flags = uint_property(bus, ap_path, "Flags");
  std::optional<uint32_t> wpa = uint_property(bus, ap_path, "WpaFlags");
  std::optional<uint32_t> rsn = uint_property(bus, ap_path, "RsnFlags");
  if (!flags || !wpa || !rsn) {
    return std::nullopt;
  }
  return Ap{std::string(bytes, length), *flags, *wpa, *rsn};
}

}  // namespace

void wifi_info(GDBusConnection* bus, const std::string& interface, FlValue* entry) {
  std::optional<Ap> ap = active_ap(bus, interface);
  if (!ap) {
    fl_value_set_string_take(entry, "wifiUnreadable", fl_value_new_string("unknown"));
    return;
  }
  fl_value_set_string_take(entry, "ssid", fl_value_new_string(ap->ssid.c_str()));
  fl_value_set_string_take(entry, "wifiFlags", fl_value_new_int(ap->flags));
  fl_value_set_string_take(entry, "wifiWpaFlags", fl_value_new_int(ap->wpa));
  fl_value_set_string_take(entry, "wifiRsnFlags", fl_value_new_int(ap->rsn));
}
