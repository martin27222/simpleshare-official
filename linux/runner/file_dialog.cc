// WHAT: Umsetzung von `file_dialog.h`: Dateiauswahl über GTK und Kopie in den eigenen Zwischenordner.
// WHY: nur Aufrufe von GLib/GTK und `Storage`; entschieden wird in Dart (`bridge.h`).

#include "runner/file_dialog.h"

#include "runner/storage.h"

void choose_paths(GtkWindow* parent, GtkFileChooserAction action, bool multiple,
                  const std::optional<std::string>& initial,
                  std::function<void(std::vector<std::string>)> done) {
  GtkFileChooserNative* dialog =
      gtk_file_chooser_native_new(nullptr, parent, action, nullptr, nullptr);
  GtkFileChooser* chooser = GTK_FILE_CHOOSER(dialog);
  gtk_file_chooser_set_select_multiple(chooser, multiple);
  gtk_file_chooser_set_local_only(chooser, TRUE);
  if (initial.has_value() && g_file_test(initial->c_str(), G_FILE_TEST_IS_DIR)) {
    gtk_file_chooser_set_current_folder(chooser, initial->c_str());
  }
  auto* callback = new std::function<void(std::vector<std::string>)>(std::move(done));
  g_signal_connect(dialog, "response", G_CALLBACK(+[](GtkNativeDialog* dialog, gint response,
                                                       gpointer data) {
                     auto* done = static_cast<std::function<void(std::vector<std::string>)>*>(data);
                     std::vector<std::string> paths;
                     if (response == GTK_RESPONSE_ACCEPT) {
                       GSList* files = gtk_file_chooser_get_filenames(GTK_FILE_CHOOSER(dialog));
                       for (GSList* file = files; file != nullptr; file = file->next) {
                         paths.emplace_back(static_cast<gchar*>(file->data));
                       }
                       g_slist_free_full(files, g_free);
                     }
                     g_object_unref(dialog);
                     (*done)(paths);
                     delete done;
                   }),
                   callback);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(dialog));
}

FlValue* copy_paths(Storage* storage, const std::vector<std::string>& paths) {
  FlValue* files = fl_value_new_list();
  for (const std::string& path : paths) {
    if (FlValue* file = storage->copy_in(path)) {
      fl_value_append_take(files, file);
    }
  }
  return files;
}
