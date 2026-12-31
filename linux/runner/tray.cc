// WHAT: Umsetzung von `tray.h`: Symbol in der Leiste mit Menü.
// WHY: Zweck und Grenzen stehen einmal in `tray.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/tray.h"

#include <libayatana-appindicator/app-indicator.h>

namespace {

void call(GtkMenuItem*, gpointer action) {
  (*static_cast<std::function<void()>*>(action))();
}

void add(GtkWidget* menu, const std::string& label, std::function<void()>* action) {
  GtkWidget* item = gtk_menu_item_new_with_label(label.c_str());
  g_signal_connect(item, "activate", G_CALLBACK(call), action);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
}

}  // namespace

Tray::Tray(Actions actions, const std::string& icon_dir) : actions_(std::move(actions)) {
  AppIndicator* indicator = app_indicator_new(APPLICATION_ID, APPLICATION_ID,
                                              APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
  app_indicator_set_icon_theme_path(indicator, icon_dir.c_str());
  indicator_ = G_OBJECT(indicator);
  g_signal_connect(indicator_, APP_INDICATOR_SIGNAL_CONNECTION_CHANGED,
                   G_CALLBACK(connection_changed), this);
}

Tray::~Tray() {
  g_object_unref(indicator_);
}

void Tray::connection_changed(GObject*, gboolean connected, gpointer self) {
  static_cast<Tray*>(self)->visible_ = connected;
}

void Tray::install(const Labels& labels) {
  GtkWidget* menu = gtk_menu_new();
  add(menu, labels.open, &actions_.open);
  add(menu, labels.send_clipboard, &actions_.send_clipboard);
  add(menu, labels.send_file, &actions_.send_file);
  add(menu, labels.sync_now, &actions_.sync_now);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  add(menu, labels.quit, &actions_.quit);
  gtk_widget_show_all(menu);
  AppIndicator* indicator = APP_INDICATOR(indicator_);
  app_indicator_set_menu(indicator, GTK_MENU(menu));
  app_indicator_set_status(indicator, APP_INDICATOR_STATUS_ACTIVE);
}
