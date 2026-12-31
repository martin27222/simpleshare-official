// WHAT: Umsetzung von `bridge.h`, Teil Linux → Dart und Fenster: Kanal, Ereignisse, Menü-Aktionen, Ruhezustand.
// WHY: Zweck und Grenzen stehen einmal in `bridge.h`; hier nur die Aufrufe von GLib/GTK.  Dart → Linux: `bridge_calls.cc`.

#include "runner/bridge.h"

#include <unistd.h>

#include <climits>

#include "runner/clipboard_box.h"
#include "runner/file_dialog.h"
#include "runner/focus.h"
#include "runner/io.h"
#include "runner/network_watch.h"
#include "runner/notices.h"
#include "runner/secrets.h"
#include "runner/storage.h"
#include "runner/tray.h"

namespace {

constexpr char kChannel[] = "simpleshare/platform";

/// Ordner der Symbole neben der ausführbaren Datei (`data/icons`, siehe `linux/CMakeLists.txt`).
std::string icon_dir() {
  char exe[PATH_MAX];
  const ssize_t length = readlink("/proc/self/exe", exe, sizeof exe - 1);
  if (length <= 0) {
    return std::string();
  }
  exe[length] = '\0';
  g_autofree gchar* dir = g_path_get_dirname(exe);
  return std::string(dir) + "/data/icons";
}


void emitted(GObject* channel, GAsyncResult* result, gpointer) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(channel), result, &error);
  if (response == nullptr) {
    g_warning("Meldung an Dart gescheitert: %s", error->message);
  }
}

}  // namespace

Bridge::Bridge(GtkApplication* app, GtkWindow* window)
    : app_(app),
      window_(window),
      io_(std::make_unique<Io>()),
      storage_(std::make_unique<Storage>()),
      secrets_(std::make_unique<Secrets>()),
      clipboard_(std::make_unique<ClipboardBox>()),
      notices_(std::make_unique<Notices>(G_APPLICATION(app))) {}

Bridge::~Bridge() {
  if (sleep_subscription_ != 0) {
    g_dbus_connection_signal_unsubscribe(system_bus_, sleep_subscription_);
  }
  g_clear_object(&system_bus_);
  g_clear_object(&channel_);
}

void Bridge::attach(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(messenger, kChannel, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel_, on_method_call, this, nullptr);
  // WHY schon jetzt: die Beobachtung braucht einen Moment, bis sie den ersten Stand kennt.
  network_ = std::make_unique<NetworkWatch>([this] { emit("networkChanged", nullptr); });
  tray_ = std::make_unique<Tray>(
      Tray::Actions{[this] { show_window(false); }, [this] { send_clipboard(); },
                    [this] { pick_and_share(); }, [this] { sync_now(); },
                    [this] { g_application_quit(G_APPLICATION(app_)); }},
      icon_dir());
  install_actions();
  watch_sleep();
  Storage* storage = storage_.get();
  io_->run(
      [storage](std::string&) -> FlValue* {
        storage->clear_incoming();
        return nullptr;
      },
      [](FlValue*) {});
}

bool Bridge::tray_visible() const {
  return tray_ != nullptr && tray_->visible();
}

// --- Linux → Dart ---

void Bridge::when_dart_ready(std::function<void()> call) {
  if (dart_ready_) {
    call();
  } else {
    waiting_for_dart_.push_back(std::move(call));
  }
}

void Bridge::emit(const char* method, FlValue* args) {
  const std::string name = method;
  FlValue* held = args == nullptr ? nullptr : fl_value_ref(args);
  when_dart_ready([this, name, held] {
    fl_method_channel_invoke_method(channel_, name.c_str(), held, nullptr, emitted, nullptr);
    if (held != nullptr) {
      fl_value_unref(held);
    }
  });
}

void Bridge::sync_now() {
  emit("backgroundSync", nullptr);
}

/// Rechner ist aufgewacht: Adressen können sich geändert haben, Wartendes liegt bereit.
void Bridge::woke_up() {
  emit("networkChanged", nullptr);
  sync_now();
}

void Bridge::share_paths(std::vector<std::string> paths) {
  Storage* storage = storage_.get();
  io_->run([storage, paths](std::string&) -> FlValue* { return copy_paths(storage, paths); },
      [this](FlValue* files) {
        g_autoptr(FlValue) intent = fl_value_new_map();
        fl_value_set_string_take(intent, "type", fl_value_new_string("share"));
        fl_value_set_string(intent, "files", files);
        emit("intent", intent);
      });
}

void Bridge::send_clipboard() {
  show_window(true);
  when_active(window_, [this] {
    g_autoptr(FlValue) intent = fl_value_new_map();
    fl_value_set_string_take(intent, "type", fl_value_new_string("clipboard"));
    emit("intent", intent);
  });
}

void Bridge::pick_and_share() {
  pick_files([this](std::vector<std::string> paths) {
    if (!paths.empty()) {
      share_paths(std::move(paths));
    }
  });
}

void Bridge::notice_tapped(const std::string& action, const std::string& item_id) {
  // „Kopieren" braucht das Fenster nur kurz (Wayland: Zwischenablage nur mit Fokus), danach
  // verbirgt `moveToBack` es wieder.  Alles andere zeigt die App.
  const bool copy = action == "copy";
  show_window(copy);
  auto tell = [this, action, item_id] {
    g_autoptr(FlValue) intent = fl_value_new_map();
    fl_value_set_string_take(intent, "type", fl_value_new_string("notice"));
    fl_value_set_string_take(intent, "action", fl_value_new_string(action.c_str()));
    if (!item_id.empty()) {
      fl_value_set_string_take(intent, "itemId", fl_value_new_string(item_id.c_str()));
    }
    emit("intent", intent);
  };
  if (copy) {
    when_active(window_, tell);
  } else {
    tell();
  }
}

void Bridge::install_actions() {
  GSimpleAction* notice = g_simple_action_new("notice", G_VARIANT_TYPE("(ss)"));
  g_signal_connect(notice, "activate",
                   G_CALLBACK(+[](GSimpleAction*, GVariant* parameter, gpointer self) {
                     const gchar* action = nullptr;
                     const gchar* item_id = nullptr;
                     g_variant_get(parameter, "(&s&s)", &action, &item_id);
                     static_cast<Bridge*>(self)->notice_tapped(action, item_id);
                   }),
                   this);
  g_action_map_add_action(G_ACTION_MAP(app_), G_ACTION(notice));
  g_object_unref(notice);

  // Ziel des Befehls `simpleshare --send-clipboard` (Tastenkürzel, siehe `my_application.cc`).
  GSimpleAction* clipboard = g_simple_action_new("send-clipboard", nullptr);
  g_signal_connect(clipboard, "activate", G_CALLBACK(+[](GSimpleAction*, GVariant*, gpointer self) {
                     static_cast<Bridge*>(self)->send_clipboard();
                   }),
                   this);
  g_action_map_add_action(G_ACTION_MAP(app_), G_ACTION(clipboard));
  g_object_unref(clipboard);
}

/// Aufwachen aus dem Ruhezustand über logind.  Fehlt der System-Bus (z. B. Container), bleibt es
/// beim Abruf-Takt von Dart.
void Bridge::watch_sleep() {
  g_autoptr(GError) error = nullptr;
  system_bus_ = g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, &error);
  if (system_bus_ == nullptr) {
    g_warning("Kein System-Bus, Aufwachen wird nicht gemeldet: %s", error->message);
    return;
  }
  sleep_subscription_ = g_dbus_connection_signal_subscribe(
      system_bus_, "org.freedesktop.login1", "org.freedesktop.login1.Manager", "PrepareForSleep",
      "/org/freedesktop/login1", nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      +[](GDBusConnection*, const gchar*, const gchar*, const gchar*, const gchar*,
          GVariant* parameters, gpointer self) {
        gboolean going_to_sleep = TRUE;
        g_variant_get(parameters, "(b)", &going_to_sleep);
        if (!going_to_sleep) {
          static_cast<Bridge*>(self)->woke_up();
        }
      },
      this, nullptr);
}

// --- Fenster ---

void Bridge::show_window(bool for_send) {
  // WHY nur Sichtbarkeit: ein offenes Fenster ohne Fokus hat der Nutzer offen gelassen; es darf
  // nach dem Senden nicht verschwinden.
  // Minimiert zählt wie verborgen: auch dann gehört das Fenster nach dem Senden wieder weg.
  GdkWindow* surface = gtk_widget_get_window(GTK_WIDGET(window_));
  const bool iconified =
      surface != nullptr && (gdk_window_get_state(surface) & GDK_WINDOW_STATE_ICONIFIED) != 0;
  const bool shown = gtk_widget_get_visible(GTK_WIDGET(window_)) && !iconified;
  // WHY `hide_after_send_ ||`: Dart ruft während desselben Sendens erneut `showApp` (Empfängerliste);
  // das Fenster ist dann schon sichtbar, soll aber danach trotzdem wieder weg.
  hide_after_send_ = for_send && (hide_after_send_ || !shown);
  gtk_window_present(window_);
}

void Bridge::move_to_back() {
  if (hide_after_send_) {
    hide_after_send_ = false;
    // WHY ohne Leistensymbol nur minimieren: ein verborgenes Fenster ließe sich dann nicht mehr
    // öffnen, die App liefe unsichtbar weiter.
    if (tray_visible()) {
      gtk_widget_hide(GTK_WIDGET(window_));
    } else {
      gtk_window_iconify(window_);
    }
  }
}

void Bridge::pick_files(std::function<void(std::vector<std::string>)> done) {
  choose_paths(window_, GTK_FILE_CHOOSER_ACTION_OPEN, true, std::nullopt, std::move(done));
}
