// WHAT: Benachrichtigungen des Systems (GNotification; unter GNOME über die Shell, sonst über den freedesktop-Dienst).  Ein Tipp darauf meldet sich über die Aktion `app.notice` zurück.
// WHY: GNotification: Teil von GLib, keine weitere Bibliothek; GNOME zeigt sie nur, wenn die `.desktop`-Datei mit der App-Kennung installiert ist (Paket, `linux/packaging/`).
#ifndef RUNNER_NOTICES_H_
#define RUNNER_NOTICES_H_

#include <gio/gio.h>

#include <optional>
#include <string>

class Notices {
 public:
  explicit Notices(GApplication* app) : app_(app) {}

  /// [action] + [item_id] kommen beim Tipp unverändert zurück (`app.notice`, Typ `(ss)`).
  void show(const std::string& key, const std::string& title, const std::string& text,
            const std::string& action, const std::optional<std::string>& item_id) const;

  void cancel(const std::string& key) const;

 private:
  GApplication* app_;
};

#endif  // RUNNER_NOTICES_H_
