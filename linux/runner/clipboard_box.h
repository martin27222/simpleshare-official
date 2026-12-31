// WHAT: Zwischenablage lesen, Text setzen und nach Frist leeren (PLAN D12, D28, D29).  Bilder gibt es unter Linux nicht (Nutzer, 2026-12-05: Bilder in der Zwischenablage weglassen).
// WHY: die Zwischenablage gehört der Sitzung; nur die native Seite kommt an sie heran, Dart entscheidet die Frist.
#ifndef RUNNER_CLIPBOARD_BOX_H_
#define RUNNER_CLIPBOARD_BOX_H_

#include <gtk/gtk.h>

#include <string>
#include <vector>

class ClipboardBox {
 public:
  /// Was beim Lesen gefunden wurde; die Kopien für Dart entstehen erst danach (Datei-Thread).
  struct Content {
    std::vector<std::string> paths;
    std::string text;
  };

  ClipboardBox();
  ~ClipboardBox();
  ClipboardBox(const ClipboardBox&) = delete;
  ClipboardBox& operator=(const ClipboardBox&) = delete;

  void set_text(const std::string& text);

  /// Leert nach [ms] – aber nur, wenn noch der eigene Inhalt darin liegt.  Ein neuer Auftrag
  /// ersetzt den alten.
  void schedule_clear(guint ms);

  /// Nur auf dem Haupt-Thread.  Lokale Dateien (z. B. im Dateimanager kopiert) vor Text.
  Content read() const;

 private:
  struct Offer;
  static void provide(GtkClipboard*, GtkSelectionData* data, guint, gpointer offer);
  static void lost(GtkClipboard*, gpointer offer);
  static gboolean clear_now(gpointer self);
  void clear_with_focus();

  GtkClipboard* board_;
  /// Zählt jedes eigene Setzen; ein verlorenes älteres Angebot ändert [owned_] nicht mehr.
  guint generation_ = 0;
  bool owned_ = false;
  guint clear_timer_ = 0;
};

#endif  // RUNNER_CLIPBOARD_BOX_H_
