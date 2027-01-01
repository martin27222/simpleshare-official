// WHAT: Symbol im Infobereich der Taskleiste mit Menü (Öffnen, Zwischenablage senden, Datei senden, Jetzt abrufen, Beenden) und Hinweise als dessen Sprechblase.
// WHY: Sprechblase statt Toast-API, braucht keine registrierte App-Kennung (fehlt einer ZIP ohne Installer); Windows 10/11 zeigen sie als Benachrichtigung.  Texte kommen aus Dart (`ready`, `showNotice`).
#ifndef RUNNER_TRAY_H_
#define RUNNER_TRAY_H_

#include <windows.h>
#include <shellapi.h>

#include <functional>
#include <optional>
#include <string>

class Tray {
 public:
  struct Actions {
    std::function<void()> open;
    std::function<void()> send_clipboard;
    std::function<void()> send_file;
    std::function<void()> sync_now;
    std::function<void()> quit;
    /// Tipp auf eine Sprechblase: Aktion + Element (siehe `showNotice`).
    std::function<void(const std::string& action, const std::string& item_id)> notice;
  };
  struct Labels {
    std::string open, send_clipboard, send_file, sync_now, quit;
  };

  /// Legt das Symbol sofort an (Menü erst mit [install]).
  Tray(HWND window, Actions actions);
  ~Tray();
  Tray(const Tray&) = delete;
  Tray& operator=(const Tray&) = delete;

  void install(const Labels& labels);
  bool visible() const { return added_; }
  void show_notice(const std::string& key, const std::string& title, const std::string& text,
                   const std::string& action, const std::optional<std::string>& item_id);
  /// Nur die zuletzt gezeigte Sprechblase lässt sich zurücknehmen; andere sind schon weg.
  void cancel_notice(const std::string& key);
  /// Für Nachrichten an das Hauptfenster; `true` = erledigt.
  bool handle(UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void add();
  void show_menu();
  NOTIFYICONDATAW base() const;

  HWND window_;
  Actions actions_;
  Labels labels_;
  bool added_ = false;
  bool menu_ready_ = false;
  UINT taskbar_created_;
  /// Zuletzt gezeigte Sprechblase.
  std::string notice_key_, notice_action_, notice_item_;
  /// Gezeigte Sprechblasen seit dem letzten Klick bzw. Zurücknehmen.
  int notices_since_click_ = 0;
};

#endif  // RUNNER_TRAY_H_
