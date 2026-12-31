// WHAT: Umsetzung von `clipboard_box.h`: Zwischenablage lesen, Text setzen und nach Frist leeren.
// WHY: Zweck und Grenzen stehen einmal in `clipboard_box.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/clipboard_box.h"

#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

#include "runner/focus.h"

struct ClipboardBox::Offer {
  ClipboardBox* box;
  guint generation;
  std::string text;
};

ClipboardBox::ClipboardBox() : board_(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD)) {}

ClipboardBox::~ClipboardBox() {
  if (clear_timer_ != 0) {
    g_source_remove(clear_timer_);
  }
}

void ClipboardBox::provide(GtkClipboard*, GtkSelectionData* data, guint, gpointer offer) {
  gtk_selection_data_set_text(data, static_cast<Offer*>(offer)->text.c_str(), -1);
}

/// GTK meldet, sobald ein anderes Programm (oder ein neues eigenes Setzen) die Ablage übernimmt.
/// WHY so statt Inhalt vergleichen: unter Wayland darf eine App ohne Fokus die Ablage nicht lesen;
/// den Verlust erfährt sie trotzdem.
void ClipboardBox::lost(GtkClipboard*, gpointer offer) {
  Offer* own = static_cast<Offer*>(offer);
  if (own->box->generation_ == own->generation) {
    own->box->owned_ = false;
  }
  delete own;
}

void ClipboardBox::set_text(const std::string& text) {
  GtkTargetList* list = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_text_targets(list, 0);
  gint count = 0;
  GtkTargetEntry* targets = gtk_target_table_new_from_list(list, &count);
  Offer* offer = new Offer{this, ++generation_, text};
  if (gtk_clipboard_set_with_data(board_, targets, count, provide, lost, offer)) {
    owned_ = true;
  } else {
    delete offer;
  }
  gtk_target_table_free(targets, count);
  gtk_target_list_unref(list);
}

gboolean ClipboardBox::clear_now(gpointer self) {
  ClipboardBox* box = static_cast<ClipboardBox*>(self);
  box->clear_timer_ = 0;
  if (box->owned_) {
    box->clear_with_focus();
  }
  return G_SOURCE_REMOVE;
}

/// Wayland (mutter) ignoriert das Leeren ohne Fokus; der Text bliebe nach der Frist liegen.
/// WHY eigenes unsichtbares 1×1-Fenster statt Hauptfenster: das Hauptfenster bekommt im
/// Hintergrund keinen Fokus und bliebe sonst vorn; so kehrt der Fokus zur anderen App zurück.
/// X11 braucht keinen Fokus → direkt leeren.
void ClipboardBox::clear_with_focus() {
#ifdef GDK_WINDOWING_WAYLAND
  if (GDK_IS_WAYLAND_DISPLAY(gdk_display_get_default())) {
    GtkWidget* helper = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_window_set_decorated(GTK_WINDOW(helper), FALSE);
    gtk_window_set_default_size(GTK_WINDOW(helper), 1, 1);
    gtk_window_set_skip_taskbar_hint(GTK_WINDOW(helper), TRUE);
    gtk_window_set_skip_pager_hint(GTK_WINDOW(helper), TRUE);
    gtk_widget_set_opacity(helper, 0);
    gtk_window_present(GTK_WINDOW(helper));
    when_active(GTK_WINDOW(helper), [this, helper] {
      // WHY erneut prüfen: während des Wartens kann ein anderes Programm die Ablage übernommen
      // haben.
      if (owned_) {
        gtk_clipboard_clear(board_);
      }
      gtk_widget_destroy(helper);
    });
    return;
  }
#endif
  gtk_clipboard_clear(board_);
}

void ClipboardBox::schedule_clear(guint ms) {
  if (clear_timer_ != 0) {
    g_source_remove(clear_timer_);
  }
  clear_timer_ = g_timeout_add(ms, clear_now, this);
}

ClipboardBox::Content ClipboardBox::read() const {
  Content content;
  gchar** uris = gtk_clipboard_wait_for_uris(board_);
  if (uris != nullptr) {
    for (gchar** uri = uris; *uri != nullptr; uri++) {
      // Nur lokale Dateien; fremde Adressen (http, smb, …) zählen nicht.
      g_autofree gchar* path = g_filename_from_uri(*uri, nullptr, nullptr);
      if (path != nullptr) {
        content.paths.emplace_back(path);
      }
    }
    g_strfreev(uris);
  }
  if (!content.paths.empty()) {
    return content;
  }
  g_autofree gchar* text = gtk_clipboard_wait_for_text(board_);
  if (text != nullptr) {
    content.text = text;
  }
  return content;
}
