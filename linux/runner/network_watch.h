// WHAT: Netz-Fakten für Dart: eigene IPv4-Adressen mit Art der Schnittstelle, volumenbegrenzt ja/nein (PLAN D26, R11), bei WLAN Name + Sicherung (D27).  Meldet jede Änderung.
// WHY: nur Fakten: welche Adresse den Empfangs-Port bekommt, entscheidet `lib/core/discovery/own_addresses.dart` (Erlaubt-Liste).
#ifndef RUNNER_NETWORK_WATCH_H_
#define RUNNER_NETWORK_WATCH_H_

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>

#include <functional>
#include <string>

class NetworkWatch {
 public:
  explicit NetworkWatch(std::function<void()> on_change);
  ~NetworkWatch();
  NetworkWatch(const NetworkWatch&) = delete;
  NetworkWatch& operator=(const NetworkWatch&) = delete;

  /// Form wie auf Android und macOS: `{interfaces: [{ip, transport}], metered}`.
  FlValue* facts() const;

  /// Art der Schnittstelle [name] nach den Angaben des Kernels (`/sys/class/net`).
  /// Öffentlich nur für den Prüflauf.
  static std::string transport(const std::string& name);

 private:
  static void changed(GNetworkMonitor*, gboolean, gpointer self);
  static void wifi_changed(GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar*,
                           GVariant* parameters, gpointer self);

  std::function<void()> on_change_;
  GNetworkMonitor* monitor_;
  gulong handler_;
  // System-Bus für NetworkManager; `nullptr` = keiner (WLAN-Name dann nicht lesbar).
  GDBusConnection* bus_;
  // Meldung von NetworkManager „WLAN-Gerät geändert" (anderer Zugangspunkt); 0 = keine.
  guint wifi_signal_ = 0;
};

#endif  // RUNNER_NETWORK_WATCH_H_
