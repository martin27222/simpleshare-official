// WHAT: Umsetzung von `bridge.h`, Teil Windows → Dart und Fenster: Kanal, Ereignisse, Menü-Aktionen, Ruhezustand, Drop.
// WHY: Zweck und Grenzen stehen einmal in `bridge.h`; hier nur die Aufrufe der Windows-API.  Dart → Windows: `bridge_calls.cpp`.
#include "runner/bridge.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include "runner/clipboard.h"
#include "runner/file_dialog.h"
#include "runner/messages.h"
#include "runner/network_watch.h"
#include "runner/secrets.h"
#include "runner/storage.h"
#include "runner/tray.h"

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

constexpr char kChannel[] = "simpleshare/platform";

std::wstring secrets_dir(const Storage& storage) {
  std::string error;
  const std::wstring files = storage.files_dir(error);
  // WHY leer weitergeben: dann scheitert jeder Zugriff auf Schlüssel mit Fehler (fail fast).
  return files.empty() ? std::wstring() : files + L"\\secrets";
}

std::vector<std::wstring> dropped(HDROP drop) {
  std::vector<std::wstring> paths;
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    const UINT length = DragQueryFileW(drop, i, nullptr, 0);
    std::wstring path(length + 1, L'\0');
    DragQueryFileW(drop, i, path.data(), length + 1);
    path.resize(length);
    paths.push_back(path);
  }
  DragFinish(drop);
  return paths;
}

}  // namespace

Bridge::Bridge(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<EncodableValue>>(
          messenger, kChannel, &flutter::StandardMethodCodec::GetInstance())),
      io_(std::make_unique<Io>(window)),
      storage_(std::make_unique<Storage>()),
      clipboard_(std::make_unique<Clipboard>(window)),
      network_(std::make_unique<NetworkWatch>(window)) {
  secrets_ = std::make_unique<Secrets>(secrets_dir(*storage_));
  tray_ = std::make_unique<Tray>(
      window, Tray::Actions{[this] { show_window(false); }, [this] { send_clipboard(); },
                            [this] { pick_and_share(); }, [this] { sync_now(); },
                            [this] { PostMessageW(window_, kQuitApp, 0, 0); },
                            [this](const std::string& action, const std::string& item) {
                              notice_tapped(action, item);
                            }});
  channel_->SetMethodCallHandler(
      [this](const Call& call, std::unique_ptr<Result> result) {
        handle(call, std::shared_ptr<Result>(std::move(result)));
      });
  DragAcceptFiles(window_, TRUE);
  Storage* storage = storage_.get();
  io_->run(
      [storage](std::string&) {
        storage->clear_incoming();
        return EncodableValue();
      },
      [](EncodableValue, std::string) {});
}

Bridge::~Bridge() {
  channel_->SetMethodCallHandler(nullptr);
  // WHY zuerst: der Hilfs-Thread kann noch einen Auftrag mit `storage_`/`secrets_` ausführen;
  // die Mitglieder fielen sonst vor dem Ende des Threads weg.
  io_.reset();
}

bool Bridge::tray_visible() const {
  return tray_ != nullptr && tray_->visible();
}

void Bridge::launch(const Launch& request) {
  if (request.send_clipboard) {
    send_clipboard();
  } else if (!request.paths.empty()) {
    share_paths(request.paths);
  } else {
    show_window(false);
  }
}

std::optional<LRESULT> Bridge::handle_message(UINT message, WPARAM wparam, LPARAM lparam) {
  if (tray_->handle(message, wparam, lparam)) {
    return 0;
  }
  switch (message) {
    case kIoDone:
      Io::deliver(lparam);
      return 0;
    case kQuitApp:
      quit();
      return 0;
    case kNetworkChanged:
      emit("networkChanged", EncodableValue());
      return 0;
    case WM_TIMER:
      if (wparam != kClipboardTimer) {
        return std::nullopt;
      }
      clipboard_->clear_now();
      return 0;
    case WM_DROPFILES:
      share_paths(dropped(reinterpret_cast<HDROP>(wparam)));
      return 0;
    case WM_COPYDATA: {
      Launch forwarded;
      if (!read_forwarded(*reinterpret_cast<const COPYDATASTRUCT*>(lparam), forwarded)) {
        return FALSE;
      }
      launch(forwarded);
      return TRUE;
    }
    case WM_POWERBROADCAST:
      // Aufgewacht: Adressen können sich geändert haben, Wartendes liegt bereit.
      if (wparam == PBT_APMRESUMEAUTOMATIC) {
        emit("networkChanged", EncodableValue());
        sync_now();
      }
      return TRUE;
    default:
      return std::nullopt;
  }
}

/// WHY nur ohne Dialog: ein offener Datei-Dialog sperrt das Fenster; sein Aufrufer liegt noch auf
/// dem Stapel und griffe nach dem Schließen auf die gelöschte Brücke zu.
void Bridge::quit() {
  if (IsWindowEnabled(window_)) {
    DestroyWindow(window_);
  } else {
    quit_after_dialog_ = true;
  }
}

/// WHY über die Nachrichtenschlange: der Aufrufer des Dialogs liegt noch auf dem Stapel.
void Bridge::dialog_closed() {
  if (quit_after_dialog_) {
    quit_after_dialog_ = false;
    PostMessageW(window_, kQuitApp, 0, 0);
  }
}

// --- Windows → Dart ---

void Bridge::when_dart_ready(std::function<void()> call) {
  if (dart_ready_) {
    call();
  } else {
    waiting_for_dart_.push_back(std::move(call));
  }
}

void Bridge::mark_dart_ready() {
  dart_ready_ = true;
  std::vector<std::function<void()>> waiting = std::move(waiting_for_dart_);
  waiting_for_dart_.clear();
  for (const std::function<void()>& run : waiting) {
    run();
  }
}

void Bridge::emit(const std::string& method, EncodableValue args) {
  auto held = std::make_shared<EncodableValue>(std::move(args));
  when_dart_ready([this, method, held] {
    channel_->InvokeMethod(method, std::make_unique<EncodableValue>(*held));
  });
}

void Bridge::sync_now() {
  emit("backgroundSync", EncodableValue());
}

void Bridge::share_paths(std::vector<std::wstring> paths) {
  start_send();
  if (paths.empty()) {
    return;
  }
  Storage* storage = storage_.get();
  io_->run([storage, paths](std::string&) { return EncodableValue(copy_paths(*storage, paths)); },
           [this](EncodableValue copied, std::string) {
             EncodableMap intent = std::get<EncodableMap>(copied);
             intent[EncodableValue("type")] = EncodableValue("share");
             emit("intent", EncodableValue(std::move(intent)));
           });
}

/// WHY ohne Fenster: unter Windows liest jede App die Zwischenablage ohne Fokus; das Fenster holt
/// Dart selbst nach vorn, wenn es die Empfängerliste zeigt (`showWindow`).
void Bridge::send_clipboard() {
  start_send();
  emit("intent", EncodableValue(EncodableMap{{EncodableValue("type"), EncodableValue("clipboard")}}));
}

void Bridge::pick_and_share() {
  std::vector<std::wstring> paths = choose_files(window_);
  dialog_closed();
  share_paths(std::move(paths));
}

/// „Kopieren" braucht unter Windows kein Fenster; alles andere zeigt die App.
void Bridge::notice_tapped(const std::string& action, const std::string& item_id) {
  if (action != "copy") {
    show_window(false);
  }
  EncodableMap intent{{EncodableValue("type"), EncodableValue("notice")},
                      {EncodableValue("action"), EncodableValue(action)}};
  if (!item_id.empty()) {
    intent[EncodableValue("itemId")] = EncodableValue(item_id);
  }
  emit("intent", EncodableValue(intent));
}

// --- Fenster ---

void Bridge::show_window(bool for_send) {
  // WHY nur Sichtbarkeit: ein offenes Fenster ohne Fokus hat der Nutzer offen gelassen; es darf
  // nach dem Senden nicht verschwinden.  Minimiert zählt wie verborgen.
  const bool shown = IsWindowVisible(window_) && !IsIconic(window_);
  // WHY `hide_after_send_ ||`: Dart ruft während desselben Sendens erneut `showApp`
  // (Empfängerliste); das Fenster ist dann schon sichtbar, soll aber danach trotzdem wieder weg.
  hide_after_send_ = for_send && (hide_after_send_ || !shown);
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window_);
}

/// WHY: ein Senden, das ohne `moveToBack` endete (Link für andere, Abbruch beim Packen), ließe
/// die Marke stehen; das nächste Senden aus dem offenen Fenster verbärge es sonst.
void Bridge::start_send() {
  hide_after_send_ = false;
}

void Bridge::move_to_back() {
  if (!hide_after_send_) {
    return;
  }
  hide_after_send_ = false;
  // WHY ohne Leistensymbol nur minimieren: ein verborgenes Fenster ließe sich dann nicht mehr
  // öffnen, die App liefe unsichtbar weiter.
  ShowWindow(window_, tray_visible() ? SW_HIDE : SW_MINIMIZE);
}
