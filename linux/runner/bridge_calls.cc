// WHAT: Umsetzung von `bridge.h`, Teil Dart → Linux: Aufträge über den Kanal ausführen und beantworten.
// WHY: Zweck und Grenzen stehen einmal in `bridge.h`; hier nur Ausführung.  Linux → Dart und Fenster: `bridge.cc`.

#include "runner/bridge.h"

#include "runner/args.h"
#include "runner/clipboard_box.h"
#include "runner/file_dialog.h"
#include "runner/io.h"
#include "runner/network_watch.h"
#include "runner/notices.h"
#include "runner/secrets.h"
#include "runner/storage.h"
#include "runner/tray.h"

namespace {

FlValue* string_or_null(const std::optional<std::string>& value) {
  return value.has_value() ? fl_value_new_string(value->c_str()) : nullptr;
}

/// Antwortet später (nach einem Dialog) – hält den Aufruf bis dahin fest.
struct Later {
  FlMethodCall* call;
  explicit Later(FlMethodCall* c) : call(FL_METHOD_CALL(g_object_ref(c))) {}
  ~Later() { g_object_unref(call); }
};

}  // namespace

void Bridge::on_method_call(FlMethodChannel*, FlMethodCall* call, gpointer self) {
  static_cast<Bridge*>(self)->handle(call);
}

/// Menü in der Leiste einrichten – Texte kommen aus Dart.  Das Tastenkürzel (`hotkey`) gilt nur
/// auf dem Mac; unter Linux richtet der Nutzer es im System ein (README „Linux").
void Bridge::configure(FlValue* args, std::string& error) {
  FlValue* menu = need_map(args, "menu", error);
  Tray::Labels labels{need_string(menu, "open", error), need_string(menu, "sendClipboard", error),
                      need_string(menu, "sendFile", error), need_string(menu, "syncNow", error),
                      need_string(menu, "quit", error)};
  if (error.empty()) {
    tray_->install(labels);
  }
}

void Bridge::handle(FlMethodCall* call) {
  const std::string method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  // WHY Gruppen: eine Kette über alle Methoden war zu verzweigt
  // (cc § Hook lint.py, Komplexität ≤ 12).
  if (handle_app(method, call, args) || handle_store(method, call, args) ||
      handle_clipboard(method, call, args) || handle_window(method, call, args) ||
      handle_pick(method, call, args)) {
    return;
  }
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  fl_method_call_respond(call, response, nullptr);
}

/// Start, Ordner, Name und Aufträge ohne Wirkung unter Linux.
/// `false` = Methode gehört nicht hierher.
bool Bridge::handle_app(const std::string& method, FlMethodCall* call, FlValue* args) {
  Storage* storage = storage_.get();
  if (method == "ready") {
    reply(call, [this, args](std::string& error) -> FlValue* {
      configure(args, error);
      if (!error.empty()) {
        return nullptr;
      }
      dart_ready_ = true;
      std::vector<std::function<void()>> waiting = std::move(waiting_for_dart_);
      waiting_for_dart_.clear();
      for (const std::function<void()>& run : waiting) {
        run();
      }
      return nullptr;
    });
  } else if (method == "dirs") {
    reply(call, [storage](std::string& error) -> FlValue* {
      const std::string files = storage->files_dir(error);
      const std::string cache = storage->cache_dir(error);
      if (!error.empty()) {
        return nullptr;
      }
      FlValue* dirs = fl_value_new_map();
      fl_value_set_string_take(dirs, "files", fl_value_new_string(files.c_str()));
      fl_value_set_string_take(dirs, "cache", fl_value_new_string(cache.c_str()));
      return dirs;
    });
  } else if (method == "deviceName") {
    reply(call, [](std::string&) -> FlValue* { return fl_value_new_string(g_get_host_name()); });
  } else if (method == "requestNotifications" || method == "applyBackground" ||
             method == "syncSoon" || method == "setShareTargets") {
    // WHY nichts zu tun: Linux fragt nicht nach Benachrichtigungen; die App läuft weiter, solange
    // sie nicht beendet wird, und Dart hält den Abruf-Takt selbst (PLAN D10, D27).  Ziele im
    // Teilen-Dialog gibt es nur auf Android (PLAN D34).
    reply(call, [](std::string&) -> FlValue* { return nullptr; });
  } else {
    return false;
  }
  return true;
}

/// Schlüsselbund und Speichern auf dem Datei-Thread.  `false` = Methode gehört nicht hierher.
bool Bridge::handle_store(const std::string& method, FlMethodCall* call, FlValue* args) {
  Storage* storage = storage_.get();
  Secrets* secrets = secrets_.get();
  // Argumente werden hier (Haupt-Thread) gelesen; ein Fehler darin beantwortet den Auftrag sofort.
  std::string error;
  if (method == "secretRead") {
    const std::string key = need_string(args, "key", error);
    io_->respond(call, [secrets, key, error](std::string& out) -> FlValue* {
      out = error;
      return out.empty() ? string_or_null(secrets->read(key, out)) : nullptr;
    });
  } else if (method == "secretWrite") {
    const std::string key = need_string(args, "key", error);
    const std::string value = need_string(args, "value", error);
    io_->respond(call, [secrets, key, value, error](std::string& out) -> FlValue* {
      out = error;
      if (out.empty()) {
        secrets->write(key, value, out);
      }
      return nullptr;
    });
  } else if (method == "secretDelete") {
    const std::string key = need_string(args, "key", error);
    io_->respond(call, [secrets, key, error](std::string& out) -> FlValue* {
      out = error;
      if (out.empty()) {
        secrets->remove(key, out);
      }
      return nullptr;
    });
  } else if (method == "saveFile") {
    const std::string path = need_string(args, "path", error);
    const std::string name = need_string(args, "name", error);
    const std::string target = need_string(args, "target", error);
    const std::optional<std::string> folder = optional_string(args, "folder", error);
    io_->respond(call, [storage, path, name, target, folder, error](std::string& out) -> FlValue* {
      out = error;
      if (out.empty()) {
        storage->save(path, name, target, folder, out);
      }
      return nullptr;
    });
  } else {
    return false;
  }
  return true;
}

/// Zwischenablage schreiben und leeren.  `false` = Methode gehört nicht hierher.
bool Bridge::handle_clipboard(const std::string& method, FlMethodCall* call, FlValue* args) {
  if (method == "setClipboardText") {
    reply(call, [this, args](std::string& error) -> FlValue* {
      const std::string text = need_string(args, "text", error);
      if (error.empty()) {
        clipboard_->set_text(text);
      }
      return nullptr;
    });
  } else if (method == "setClipboardImage") {
    reply(call, [](std::string& error) -> FlValue* {
      fail(error, "Bilder in der Zwischenablage gibt es unter Linux nicht");
      return nullptr;
    });
  } else if (method == "scheduleClipboardClear") {
    reply(call, [this, args](std::string& error) -> FlValue* {
      const int64_t ms = need_int(args, "ms", error);
      if (ms < 0 || ms > G_MAXUINT) {
        fail(error, "Frist außerhalb des Bereichs");
      }
      if (error.empty()) {
        clipboard_->schedule_clear(static_cast<guint>(ms));
      }
      return nullptr;
    });
  } else {
    return false;
  }
  return true;
}

/// Benachrichtigungen, Netz und Fenster.  `false` = Methode gehört nicht hierher.
bool Bridge::handle_window(const std::string& method, FlMethodCall* call, FlValue* args) {
  if (method == "showNotice") {
    reply(call, [this, args](std::string& error) -> FlValue* {
      const std::string key = need_string(args, "key", error);
      const std::string title = need_string(args, "title", error);
      const std::string text = need_string(args, "text", error);
      const std::string action = need_string(args, "action", error);
      const std::optional<std::string> item_id = optional_string(args, "itemId", error);
      if (error.empty()) {
        notices_->show(key, title, text, action, item_id);
      }
      return nullptr;
    });
  } else if (method == "cancelNotice") {
    reply(call, [this, args](std::string& error) -> FlValue* {
      const std::string key = need_string(args, "key", error);
      if (error.empty()) {
        notices_->cancel(key);
      }
      return nullptr;
    });
  } else if (method == "network") {
    reply(call, [this](std::string&) { return network_->facts(); });
  } else if (method == "moveToBack") {
    reply(call, [this](std::string&) -> FlValue* {
      move_to_back();
      return nullptr;
    });
  } else if (method == "showWindow") {
    reply(call, [this](std::string&) -> FlValue* {
      show_window(true);
      return nullptr;
    });
  } else {
    return false;
  }
  return true;
}

/// Dateien wählen oder aus der Zwischenablage lesen (Kopien auf dem Datei-Thread).
/// `false` = Methode gehört nicht hierher.
bool Bridge::handle_pick(const std::string& method, FlMethodCall* call, FlValue* args) {
  Storage* storage = storage_.get();
  // Argumente werden hier (Haupt-Thread) gelesen; ein Fehler darin beantwortet den Auftrag sofort.
  std::string error;
  if (method == "readClipboard") {
    // Lesen auf dem Haupt-Thread, Kopien der Dateien auf dem Datei-Thread.
    const ClipboardBox::Content content = clipboard_->read();
    io_->respond(call, [storage, content](std::string&) -> FlValue* {
      if (content.paths.empty() && content.text.empty()) {
        return nullptr;
      }
      FlValue* result = fl_value_new_map();
      if (!content.paths.empty()) {
        fl_value_set_string_take(result, "files", copy_paths(storage, content.paths));
      } else {
        fl_value_set_string_take(result, "text", fl_value_new_string(content.text.c_str()));
      }
      return result;
    });
  } else if (method == "pickFiles") {
    auto later = std::make_shared<Later>(call);
    pick_files([this, storage, later](std::vector<std::string> paths) {
      if (paths.empty()) {
        reply(later->call, [](std::string&) -> FlValue* { return nullptr; });
        return;
      }
      io_->respond(later->call, [storage, paths](std::string&) -> FlValue* {
        return copy_paths(storage, paths);
      });
    });
  } else if (method == "pickFolder") {
    const std::optional<std::string> initial = optional_string(args, "initial", error);
    if (!error.empty()) {
      reply_error(call, error);
      return true;
    }
    auto later = std::make_shared<Later>(call);
    choose_paths(window_, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER, false, initial,
                 [storage, later](std::vector<std::string> paths) {
                   reply(later->call, [storage, &paths](std::string& error) -> FlValue* {
                     return paths.empty() ? nullptr : storage->adopt_folder(paths.front(), error);
                   });
                 });
  } else {
    return false;
  }
  return true;
}
