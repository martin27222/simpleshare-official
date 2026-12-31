// WHAT: Warten, bis ein Fenster den Fokus hat (für Zugriffe auf die Zwischenablage).
// WHY: unter Wayland darf nur eine App mit Fokus die Zwischenablage lesen oder leeren; Senden (bridge.cc) und Leeren (clipboard_box.cc) brauchen dasselbe Warten.
#ifndef RUNNER_FOCUS_H_
#define RUNNER_FOCUS_H_

#include <gtk/gtk.h>

#include <functional>

/// Ruft [done] genau einmal: sobald [window] den Fokus hat, spätestens nach einer festen Frist.
void when_active(GtkWindow* window, std::function<void()> done);

#endif  // RUNNER_FOCUS_H_
