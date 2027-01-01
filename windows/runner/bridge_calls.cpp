// WHAT: Umsetzung von `bridge.h`, Teil Dart → Windows: Aufträge über den Kanal ausführen und beantworten.
// WHY: Zweck und Grenzen stehen einmal in `bridge.h`; hier nur Ausführung.  Windows → Dart und Fenster: `bridge.cpp`.
#include <windows.h>
#include <shellapi.h>

#include "runner/args.h"
#include "runner/bridge.h"
#include "runner/clipboard.h"
#include "runner/file_dialog.h"
#include "runner/network_watch.h"
#include "runner/secrets.h"
#include "runner/storage.h"
#include "runner/text.h"
#include "runner/tray.h"

using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

EncodableValue string_or_null(const std::optional<std::string>& value) {
  return value.has_value() ? EncodableValue(*value) : EncodableValue();
}

std::string computer_name() {
  wchar_t name[256];
  DWORD size = 256;
  return GetComputerNameExW(ComputerNamePhysicalDnsHostname, name, &size)
             ? to_utf8(std::wstring(name, size))
             : std::string();
}

EncodableValue nothing(std::string&) {
  return EncodableValue();
}

}  // namespace

/// Menü in der Leiste einrichten – Texte kommen aus Dart.  Das Tastenkürzel (`hotkey`) gilt nur
/// auf dem Mac.
void Bridge::configure(const EncodableValue* args, std::string& error) {
  const EncodableMap* menu = need_map(args, "menu", error);
  Tray::Labels labels{need_string(menu, "open", error), need_string(menu, "sendClipboard", error),
                      need_string(menu, "sendFile", error), need_string(menu, "syncNow", error),
                      need_string(menu, "quit", error)};
  if (error.empty()) {
    tray_->install(labels);
  }
}

void Bridge::handle(const Call& call, std::shared_ptr<Result> result) {
  const std::string& method = call.method_name();
  const EncodableValue* args = call.arguments();
  // WHY Gruppen: eine Kette über alle Methoden wäre zu verzweigt (cc § Hook lint.py, ≤ 12).
  if (handle_app(method, args, result) || handle_store(method, args, result) ||
      handle_clipboard(method, args, result) || handle_window(method, args, result) ||
      handle_pick(method, args, result)) {
    return;
  }
  result->NotImplemented();
}

/// Start, Ordner, Name und Aufträge ohne Wirkung unter Windows.  `false` = gehört nicht hierher.
bool Bridge::handle_app(const std::string& method, const EncodableValue* args,
                        std::shared_ptr<Result>& result) {
  Storage* storage = storage_.get();
  if (method == "ready") {
    reply(*result, [this, args](std::string& error) {
      configure(args, error);
      if (error.empty()) {
        mark_dart_ready();
      }
      return EncodableValue();
    });
  } else if (method == "dirs") {
    reply(*result, [storage](std::string& error) {
      const std::wstring files = storage->files_dir(error);
      const std::wstring cache = storage->cache_dir(error);
      return error.empty() ? EncodableValue(EncodableMap{
                                 {EncodableValue("files"), EncodableValue(to_utf8(files))},
                                 {EncodableValue("cache"), EncodableValue(to_utf8(cache))}})
                           : EncodableValue();
    });
  } else if (method == "deviceName") {
    reply(*result, [](std::string& error) {
      const std::string name = computer_name();
      if (name.empty()) {
        fail(error, win_error("Gerätename fehlt"));
      }
      return EncodableValue(name);
    });
  } else if (method == "requestNotifications" || method == "applyBackground" ||
             method == "syncSoon" || method == "setShareTargets") {
    // WHY nichts zu tun: Windows fragt nicht nach Sprechblasen; die App läuft weiter, solange
    // sie nicht beendet wird, und Dart hält den Abruf-Takt selbst (PLAN D10, D27).  Ziele im
    // Teilen-Dialog gibt es nur auf Android (PLAN D34).
    reply(*result, nothing);
  } else {
    return false;
  }
  return true;
}

/// Schlüssel und Speichern auf dem Datei-Thread.  `false` = gehört nicht hierher.
bool Bridge::handle_store(const std::string& method, const EncodableValue* args,
                          std::shared_ptr<Result>& result) {
  Storage* storage = storage_.get();
  Secrets* secrets = secrets_.get();
  // Argumente werden hier (Haupt-Thread) gelesen; ein Fehler darin beantwortet den Auftrag gleich.
  std::string error;
  const EncodableMap* map = as_map(args, error);
  if (method == "secretRead") {
    const std::string key = need_string(map, "key", error);
    io_->respond(result, [secrets, key, error](std::string& out) {
      out = error;
      return out.empty() ? string_or_null(secrets->read(key, out)) : EncodableValue();
    });
  } else if (method == "secretWrite") {
    const std::string key = need_string(map, "key", error);
    const std::string value = need_string(map, "value", error);
    io_->respond(result, [secrets, key, value, error](std::string& out) {
      out = error;
      if (out.empty()) {
        secrets->write(key, value, out);
      }
      return EncodableValue();
    });
  } else if (method == "secretDelete") {
    const std::string key = need_string(map, "key", error);
    io_->respond(result, [secrets, key, error](std::string& out) {
      out = error;
      if (out.empty()) {
        secrets->remove(key, out);
      }
      return EncodableValue();
    });
  } else if (method == "saveFile") {
    const std::string path = need_string(map, "path", error);
    const std::string name = need_string(map, "name", error);
    const std::string target = need_string(map, "target", error);
    const std::optional<std::string> folder = optional_string(map, "folder", error);
    io_->respond(result, [storage, path, name, target, folder, error](std::string& out) {
      out = error;
      if (out.empty()) {
        storage->save(path, name, target, folder, out);
      }
      return EncodableValue();
    });
  } else {
    return false;
  }
  return true;
}

/// Zwischenablage schreiben und leeren.  `false` = gehört nicht hierher.
bool Bridge::handle_clipboard(const std::string& method, const EncodableValue* args,
                              std::shared_ptr<Result>& result) {
  Clipboard* clipboard = clipboard_.get();
  if (method == "setClipboardText") {
    reply(*result, [clipboard, args](std::string& error) {
      const std::string text = need_string(as_map(args, error), "text", error);
      if (error.empty()) {
        clipboard->set_text(text, error);
      }
      return EncodableValue();
    });
  } else if (method == "setClipboardImage") {
    reply(*result, [](std::string& error) {
      fail(error, "Bilder in der Zwischenablage gibt es unter Windows noch nicht");
      return EncodableValue();
    });
  } else if (method == "scheduleClipboardClear") {
    reply(*result, [clipboard, args](std::string& error) {
      const int64_t ms = need_int(as_map(args, error), "ms", error);
      if (ms < 0 || ms > USER_TIMER_MAXIMUM) {
        fail(error, "Frist außerhalb des Bereichs");
      }
      if (error.empty()) {
        clipboard->schedule_clear(static_cast<UINT>(ms));
      }
      return EncodableValue();
    });
  } else {
    return false;
  }
  return true;
}

/// Sprechblasen, Netz, Fenster und Einstellungen.  `false` = gehört nicht hierher.
bool Bridge::handle_window(const std::string& method, const EncodableValue* args,
                           std::shared_ptr<Result>& result) {
  Tray* tray = tray_.get();
  if (method == "showNotice") {
    reply(*result, [tray, args](std::string& error) {
      const EncodableMap* map = as_map(args, error);
      const std::string key = need_string(map, "key", error);
      const std::string title = need_string(map, "title", error);
      const std::string text = need_string(map, "text", error);
      const std::string action = need_string(map, "action", error);
      const std::optional<std::string> item_id = optional_string(map, "itemId", error);
      if (error.empty()) {
        tray->show_notice(key, title, text, action, item_id);
      }
      return EncodableValue();
    });
  } else if (method == "cancelNotice") {
    reply(*result, [tray, args](std::string& error) {
      const std::string key = need_string(as_map(args, error), "key", error);
      if (error.empty()) {
        tray->cancel_notice(key);
      }
      return EncodableValue();
    });
  } else if (method == "network") {
    reply(*result, [this](std::string&) { return network_->facts(); });
  } else if (method == "moveToBack") {
    reply(*result, [this](std::string&) {
      move_to_back();
      return EncodableValue();
    });
  } else if (method == "showWindow") {
    reply(*result, [this](std::string&) {
      show_window(true);
      return EncodableValue();
    });
  } else if (method == "locationSettings") {
    // Standort für Desktop-Apps (WLAN-Name, Windows 11 24H2+).
    ShellExecuteW(nullptr, L"open", L"ms-settings:privacy-location", nullptr, nullptr, SW_SHOWNORMAL);
    reply(*result, nothing);
  } else {
    return false;
  }
  return true;
}

/// Dateien wählen oder aus der Zwischenablage lesen (Kopien auf dem Datei-Thread).
/// `false` = gehört nicht hierher.
bool Bridge::handle_pick(const std::string& method, const EncodableValue* args,
                         std::shared_ptr<Result>& result) {
  Storage* storage = storage_.get();
  std::string error;
  if (method == "readClipboard") {
    const Clipboard::Content content = clipboard_->read(error);
    io_->respond(result, [storage, content, error](std::string& out) {
      out = error;
      if (!out.empty() || (content.paths.empty() && content.text.empty())) {
        return EncodableValue();
      }
      return content.paths.empty()
                 ? EncodableValue(EncodableMap{{EncodableValue("text"), EncodableValue(content.text)}})
                 : EncodableValue(copy_paths(*storage, content.paths));
    });
  } else if (method == "pickFiles") {
    const std::vector<std::wstring> paths = choose_files(window_);
    dialog_closed();
    io_->respond(result, [storage, paths](std::string&) {
      // WHY nur die Liste: der Dialog bietet keine Ordner an; ist nichts lesbar, meldet Dart es.
      return paths.empty() ? EncodableValue() : copy_paths(*storage, paths)[EncodableValue("files")];
    });
  } else if (method == "pickFolder") {
    const std::optional<std::string> initial = optional_string(as_map(args, error), "initial", error);
    if (!error.empty()) {
      answer(*result, EncodableValue(), error);
      return true;
    }
    const std::optional<std::wstring> folder =
        choose_folder(window_, initial.has_value() ? std::optional<std::wstring>(to_wide(*initial))
                                                   : std::nullopt);
    dialog_closed();
    reply(*result, [storage, folder](std::string& out) {
      return folder.has_value() ? storage->adopt_folder(*folder, out) : EncodableValue();
    });
  } else {
    return false;
  }
  return true;
}
