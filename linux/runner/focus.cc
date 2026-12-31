// WHAT: Umsetzung von `focus.h`: Warten auf den Fokus eines Fensters mit fester Frist.
// WHY: Zweck steht einmal in `focus.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/focus.h"

#include <utility>

namespace {

/// Wie lange ein Zugriff auf die Zwischenablage höchstens auf den Fokus wartet.
constexpr guint kFocusWaitMs = 1000;

/// Ruft [done] einmal: sobald [window] den Fokus hat, spätestens nach [kFocusWaitMs].
/// WHY: unter Wayland darf nur das Fenster mit Fokus die Zwischenablage lesen.
struct FocusWait {
  GtkWindow* window;
  std::function<void()> done;
  gulong handler = 0;
  guint timer = 0;

  void finish() {
    g_signal_handler_disconnect(window, handler);
    g_source_remove(timer);
    std::function<void()> call = std::move(done);
    delete this;
    call();
  }
  static void on_active(GObject*, GParamSpec*, gpointer self) {
    FocusWait* wait = static_cast<FocusWait*>(self);
    if (gtk_window_is_active(wait->window)) {
      wait->finish();
    }
  }
  static gboolean on_timeout(gpointer self) {
    FocusWait* wait = static_cast<FocusWait*>(self);
    wait->timer = 0;
    g_signal_handler_disconnect(wait->window, wait->handler);
    std::function<void()> call = std::move(wait->done);
    delete wait;
    call();
    return G_SOURCE_REMOVE;
  }
};

}  // namespace

void when_active(GtkWindow* window, std::function<void()> done) {
  if (gtk_window_is_active(window)) {
    done();
    return;
  }
  FocusWait* wait = new FocusWait{window, std::move(done)};
  wait->handler =
      g_signal_connect(window, "notify::is-active", G_CALLBACK(FocusWait::on_active), wait);
  wait->timer = g_timeout_add(kFocusWaitMs, FocusWait::on_timeout, wait);
}
