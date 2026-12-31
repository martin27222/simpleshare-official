// WHAT: Brücke zwischen Dart und Linux: EIN Kanal, über den Dart Aufträge erteilt und Linux Ereignisse meldet (Gegenstück zu `Bridge.kt` und `Bridge.swift`; Dart-Seite: `lib/platform/channel_platform.dart`).
// WHY: nur ausführen: jede Entscheidung fällt in Dart (`lib/app`); hier steht kein „wenn … dann" über Einstellungen oder Inhalte (Constitution: Entscheiden ≠ Ausführen).
#ifndef RUNNER_BRIDGE_H_
#define RUNNER_BRIDGE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

class Storage;
class Secrets;
class ClipboardBox;
class Notices;
class NetworkWatch;
class Tray;
class Io;

class Bridge {
 public:
  Bridge(GtkApplication* app, GtkWindow* window);
  ~Bridge();
  Bridge(const Bridge&) = delete;
  Bridge& operator=(const Bridge&) = delete;

  /// Verbindet den Kanal.  Einmal je Prozess.
  void attach(FlBinaryMessenger* messenger);

  /// Dateien aus Drop, „Öffnen mit" oder Auswahl: erst in den eigenen Zwischenordner kopieren,
  /// dann melden.  WHY kopieren: Dart löscht die gemeldete Datei nach dem Einreihen – das
  /// Original des Nutzers darf das nie sein.
  void share_paths(std::vector<std::string> paths);

  /// Tastenkürzel (Befehl `simpleshare --send-clipboard`) oder Menüpunkt (PLAN D28).
  void send_clipboard();

  /// Menüpunkt „Datei senden".
  void pick_and_share();

  /// Abruf anstoßen (PLAN D10: Menüpunkt, Rechner aufgewacht).
  void sync_now();

  /// [for_send]: Dart braucht das Fenster nur für die Empfängerliste bzw. einen Zugriff auf die
  /// Zwischenablage → danach wieder verbergen.
  void show_window(bool for_send);

  /// Das Leistensymbol ist sichtbar (GNOME: nur mit AppIndicator-Erweiterung, PLAN R13).
  bool tray_visible() const;

 private:
  void handle(FlMethodCall* call);
  bool handle_app(const std::string& method, FlMethodCall* call, FlValue* args);
  bool handle_store(const std::string& method, FlMethodCall* call, FlValue* args);
  bool handle_clipboard(const std::string& method, FlMethodCall* call, FlValue* args);
  bool handle_window(const std::string& method, FlMethodCall* call, FlValue* args);
  bool handle_pick(const std::string& method, FlMethodCall* call, FlValue* args);
  void configure(FlValue* args, std::string& error);
  void emit(const char* method, FlValue* args);
  void when_dart_ready(std::function<void()> call);
  void notice_tapped(const std::string& action, const std::string& item_id);
  void woke_up();
  void move_to_back();
  void pick_files(std::function<void(std::vector<std::string>)> done);
  void install_actions();
  void watch_sleep();

  static void on_method_call(FlMethodChannel* channel, FlMethodCall* call, gpointer self);

  GtkApplication* app_;
  GtkWindow* window_;
  FlMethodChannel* channel_ = nullptr;
  bool dart_ready_ = false;
  std::vector<std::function<void()>> waiting_for_dart_;
  bool hide_after_send_ = false;
  guint sleep_subscription_ = 0;
  GDBusConnection* system_bus_ = nullptr;

  std::unique_ptr<Io> io_;
  std::unique_ptr<Storage> storage_;
  std::unique_ptr<Secrets> secrets_;
  std::unique_ptr<ClipboardBox> clipboard_;
  std::unique_ptr<Notices> notices_;
  std::unique_ptr<NetworkWatch> network_;
  std::unique_ptr<Tray> tray_;
};

#endif  // RUNNER_BRIDGE_H_
