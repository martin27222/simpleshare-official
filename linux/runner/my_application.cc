// WHAT: Linux-App: genau EIN laufender Prozess je Nutzer.  Weitere Aufrufe (Starter, „Öffnen mit", Tastenkürzel `simpleshare --send-clipboard`) reichen ihren Auftrag an diesen weiter.
// WHY: eine Instanz: genau ein Sync je Gerät (PLAN Architektur); ein Fenster, ein offener Port.
#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include <memory>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "runner/bridge.h"

struct _MyApplication {
  GtkApplication parent_instance;
  GtkWindow* window;
  Bridge* bridge;
  /// Fenster zeigen, sobald Flutter das erste Bild liefert (vorher wäre es schwarz).
  bool show_on_first_frame;
  bool first_frame;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void first_frame_cb(MyApplication* self, FlView*) {
  self->first_frame = true;
  if (self->show_on_first_frame) {
    gtk_window_present(self->window);
  }
}

/// Schließen verbirgt das Fenster nur, solange das Leistensymbol sichtbar ist: dort lässt sich die
/// App wieder öffnen und beenden.  Ohne Symbol beendet Schließen die App (sonst liefe sie unsichtbar
/// und unbeendbar weiter).
static gboolean delete_cb(GtkWidget* window, GdkEvent*, MyApplication* self) {
  if (self->bridge->tray_visible()) {
    gtk_widget_hide(window);
    return TRUE;
  }
  return FALSE;
}

/// Drop einer oder mehrerer Dateien auf das Fenster (PLAN D32).
static void drop_cb(GtkWidget*, GdkDragContext* context, gint, gint, GtkSelectionData* data, guint,
                    guint time, MyApplication* self) {
  gchar** uris = gtk_selection_data_get_uris(data);
  std::vector<std::string> paths;
  if (uris != nullptr) {
    for (gchar** uri = uris; *uri != nullptr; uri++) {
      g_autofree gchar* path = g_filename_from_uri(*uri, nullptr, nullptr);
      if (path != nullptr) {
        paths.emplace_back(path);
      }
    }
    g_strfreev(uris);
  }
  gtk_drag_finish(context, !paths.empty(), FALSE, time);
  if (!paths.empty()) {
    self->bridge->share_paths(std::move(paths));
  }
}

// GApplication::startup: einmal im ersten Prozess.  Fenster und Flutter starten hier, damit auch
// ein Start über „Öffnen mit" oder das Tastenkürzel die Dart-Seite hat.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window = GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  gtk_window_set_default_size(window, 480, 720);
  gtk_window_set_title(window, "SimpleShare");
  gtk_window_set_icon_name(window, APPLICATION_ID);
  // WHY vor Flutter: `FlView` hängt beim Realisieren selbst an „delete-event“ und beendet die App;
  // wer zuerst verbunden ist, läuft zuerst – nur so kann `delete_cb` das Fenster verbergen.
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_cb), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  FlView* view = fl_view_new(project);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb), self);
  gtk_widget_realize(GTK_WIDGET(view));
  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  static const GtkTargetEntry kUris[] = {{const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_dest_set(GTK_WIDGET(window), GTK_DEST_DEFAULT_ALL, kUris, 1, GDK_ACTION_COPY);
  g_signal_connect(window, "drag-data-received", G_CALLBACK(drop_cb), self);

  self->bridge = new Bridge(GTK_APPLICATION(application), window);
  self->bridge->attach(fl_engine_get_binary_messenger(fl_view_get_engine(view)));
  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// GApplication::activate: Start ohne Dateien, oder ein weiterer Aufruf → Fenster nach vorn.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  self->show_on_first_frame = true;
  if (self->first_frame) {
    gtk_window_present(self->window);
  }
}

// GApplication::open: „Öffnen mit", Drop auf den Starter, `simpleshare <dateien>`.
// Das Fenster holt Dart selbst nach vorn, wenn es die Empfängerliste zeigt.
static void my_application_open(GApplication* application, GFile** files, gint count,
                                const gchar*) {
  std::vector<std::string> paths;
  for (gint i = 0; i < count; i++) {
    g_autofree gchar* path = g_file_get_path(files[i]);
    if (path != nullptr) {
      paths.emplace_back(path);
    }
  }
  MY_APPLICATION(application)->bridge->share_paths(std::move(paths));
}

// Im aufrufenden Prozess: `--send-clipboard` an die laufende Instanz weiterreichen.
static gint handle_local_options(GApplication* application, GVariantDict* options, gpointer) {
  if (!g_variant_dict_contains(options, "send-clipboard")) {
    return -1;  // weiter wie gewohnt: activate bzw. open
  }
  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Anmeldung gescheitert: %s", error->message);
    return 1;
  }
  g_action_group_activate_action(G_ACTION_GROUP(application), "send-clipboard", nullptr);
  // Erster Prozess (keiner lief): weiterlaufen, damit Dart den Auftrag ausführt.
  return g_application_get_is_remote(application) ? 0 : -1;
}

static void my_application_shutdown(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  delete self->bridge;
  self->bridge = nullptr;
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->open = my_application_open;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
}

static void my_application_init(MyApplication* self) {
  self->window = nullptr;
  self->bridge = nullptr;
  self->show_on_first_frame = false;
  self->first_frame = false;
  static const GOptionEntry kOptions[] = {
      {"send-clipboard", 0, 0, G_OPTION_ARG_NONE, nullptr,
       "Zwischenablage an alle senden (für ein Tastenkürzel)", nullptr},
      {nullptr, 0, 0, G_OPTION_ARG_NONE, nullptr, nullptr, nullptr}};
  g_application_add_main_option_entries(G_APPLICATION(self), kOptions);
  g_signal_connect(self, "handle-local-options", G_CALLBACK(handle_local_options), nullptr);
}

MyApplication* my_application_new() {
  // Programmname = App-Kennung: so ordnet der Desktop Fenster und Hinweise der `.desktop`-Datei zu.
  g_set_prgname(APPLICATION_ID);
  return MY_APPLICATION(g_object_new(my_application_get_type(), "application-id", APPLICATION_ID,
                                     "flags", G_APPLICATION_HANDLES_OPEN, nullptr));
}
