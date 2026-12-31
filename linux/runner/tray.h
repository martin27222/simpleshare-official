// WHAT: Symbol in der Leiste mit Menü (PLAN D32): Öffnen, Zwischenablage senden, Datei senden, Jetzt abrufen, Beenden.  Texte kommen aus Dart (`ready`).
// WHY: AppIndicator (Ayatana): Standard der Linux-Desktops für Leistensymbole; GNOME zeigt es nur mit der Erweiterung „AppIndicator" (PLAN R13).  Ohne sie bleibt das Fenster der einzige Weg.
#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <gtk/gtk.h>

#include <functional>
#include <string>

class Tray {
 public:
  struct Labels {
    std::string open, send_clipboard, send_file, sync_now, quit;
  };
  struct Actions {
    std::function<void()> open, send_clipboard, send_file, sync_now, quit;
  };

  /// [icon_dir]: Ordner mit `hicolor/…/<APPLICATION_ID>.svg` neben der App (ohne Installation).
  explicit Tray(Actions actions, const std::string& icon_dir);
  ~Tray();
  Tray(const Tray&) = delete;
  Tray& operator=(const Tray&) = delete;

  /// Legt das Menü an bzw. ersetzt seine Texte.
  void install(const Labels& labels);

  /// Eine Leiste hat das Symbol angenommen.
  bool visible() const { return visible_; }

 private:
  static void connection_changed(GObject*, gboolean connected, gpointer self);

  Actions actions_;
  GObject* indicator_;
  bool visible_ = false;
};

#endif  // RUNNER_TRAY_H_
