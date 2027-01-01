// WHAT: Brücke zwischen Dart und Windows: EIN Kanal, über den Dart Aufträge erteilt und Windows Ereignisse meldet (Gegenstück zu `linux/runner/bridge.h`; Dart-Seite: `lib/platform/channel_platform.dart`).
// WHY: nur ausführen: jede Entscheidung fällt in Dart (`lib/app`); hier steht kein „wenn … dann" über Einstellungen oder Inhalte (Constitution: Entscheiden ≠ Ausführen).
#ifndef RUNNER_BRIDGE_H_
#define RUNNER_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "runner/forward.h"
#include "runner/io.h"

class Storage;
class Secrets;
class Clipboard;
class NetworkWatch;
class Tray;

class Bridge {
 public:
  Bridge(HWND window, flutter::BinaryMessenger* messenger);
  ~Bridge();
  Bridge(const Bridge&) = delete;
  Bridge& operator=(const Bridge&) = delete;

  /// Aufruf mit Dateien oder `--send-clipboard` (erster Start oder weitergereicht, `forward.h`).
  void launch(const Launch& request);
  /// Nachrichten an das Hauptfenster, die die Brücke betreffen; sonst `nullopt`.
  std::optional<LRESULT> handle_message(UINT message, WPARAM wparam, LPARAM lparam);
  /// Das Leistensymbol ist da: Schließen verbirgt dann nur das Fenster.
  bool tray_visible() const;

 private:
  using Call = flutter::MethodCall<flutter::EncodableValue>;

  // Windows → Dart (bridge.cpp)
  void emit(const std::string& method, flutter::EncodableValue args);
  void when_dart_ready(std::function<void()> call);
  void share_paths(std::vector<std::wstring> paths);
  void send_clipboard();
  void pick_and_share();
  void sync_now();
  void notice_tapped(const std::string& action, const std::string& item_id);
  /// [for_send]: Dart braucht das Fenster nur für die Empfängerliste → danach wieder verbergen.
  void show_window(bool for_send);
  void move_to_back();
  /// Beginn eines Sendens von außen (Ablage, Leiste, zweiter Aufruf).
  void start_send();
  /// „Beenden" (`kQuitApp`): schließt das Fenster; bei offenem Dialog erst nach [dialog_closed].
  void quit();
  void dialog_closed();

  // Dart → Windows (bridge_calls.cpp)
  void handle(const Call& call, std::shared_ptr<Result> result);
  bool handle_app(const std::string& method, const flutter::EncodableValue* args,
                  std::shared_ptr<Result>& result);
  bool handle_store(const std::string& method, const flutter::EncodableValue* args,
                    std::shared_ptr<Result>& result);
  bool handle_clipboard(const std::string& method, const flutter::EncodableValue* args,
                        std::shared_ptr<Result>& result);
  bool handle_window(const std::string& method, const flutter::EncodableValue* args,
                     std::shared_ptr<Result>& result);
  bool handle_pick(const std::string& method, const flutter::EncodableValue* args,
                   std::shared_ptr<Result>& result);
  void configure(const flutter::EncodableValue* args, std::string& error);
  void mark_dart_ready();

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool dart_ready_ = false;
  std::vector<std::function<void()>> waiting_for_dart_;
  bool hide_after_send_ = false;
  bool quit_after_dialog_ = false;

  std::unique_ptr<Io> io_;
  std::unique_ptr<Storage> storage_;
  std::unique_ptr<Secrets> secrets_;
  std::unique_ptr<Clipboard> clipboard_;
  std::unique_ptr<NetworkWatch> network_;
  std::unique_ptr<Tray> tray_;
};

#endif  // RUNNER_BRIDGE_H_
