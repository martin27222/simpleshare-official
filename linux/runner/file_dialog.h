// WHAT: Dateiauswahl des Systems und Kopie gewählter Dateien als Liste für Dart (`IncomingFile`).
// WHY: Teil der Brücke (`bridge.h`), eigene Datei, weil Linux → Dart und Dart → Linux beide sie brauchen.
#ifndef RUNNER_FILE_DIALOG_H_
#define RUNNER_FILE_DIALOG_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <functional>
#include <optional>
#include <string>
#include <vector>

class Storage;

/// Dialog des Systems (über das Portal, falls vorhanden); [done] bekommt die gewählten Pfade,
/// leer = abgebrochen.
void choose_paths(GtkWindow* parent, GtkFileChooserAction action, bool multiple,
                  const std::optional<std::string>& initial,
                  std::function<void(std::vector<std::string>)> done);

/// Kopien der Dateien unter [paths] als Liste für Dart (`IncomingFile`); Unlesbares fällt weg.
FlValue* copy_paths(Storage* storage, const std::vector<std::string>& paths);

#endif  // RUNNER_FILE_DIALOG_H_
