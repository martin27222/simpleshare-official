// WHAT: Dateien zwischen Linux und dem App-Ordner bewegen: Geteiltes hereinkopieren, Empfangenes in Downloads oder einen gewählten Ordner schreiben (PLAN D11).
// WHY: alles über diese Datei: nach außen schreibt die App nur hier, und nur in `Downloads` oder einen Ordner, den der Nutzer selbst gewählt hat.  Fehler setzen [error] (siehe `args.h`).
#ifndef RUNNER_STORAGE_H_
#define RUNNER_STORAGE_H_

#include <flutter_linux/flutter_linux.h>

#include <optional>
#include <string>

class Storage {
 public:
  /// App-Datenordner (`~/.local/share/simpleshare`, 0700: nur der angemeldete Nutzer).
  std::string files_dir(std::string& error) const;

  /// Zwischenspeicher (`~/.cache/simpleshare`, 0700).
  std::string cache_dir(std::string& error) const;

  /// Reste eines früheren Laufs (Kopien, die Dart nie abgeholt hat).
  void clear_incoming() const;

  /// Kopiert die Datei unter [path] in den Zwischenordner → `{path, name, mime?}`.
  /// `nullptr`, wenn sie keine lesbare einfache Datei ist (Ordner, Gerät, kein Zugriff).
  FlValue* copy_in(const std::string& path) const;

  /// [target]: `downloads` oder `folder` (dann mit [folder]).
  /// Überschreibt nie: bei Namensgleichheit entsteht „name (2).ext".
  void save(const std::string& path, const std::string& name, const std::string& target,
            const std::optional<std::string>& folder, std::string& error) const;

  /// Kennung + Anzeigename eines gewählten Zielordners.  Die Kennung ist der absolute Pfad.
  /// WHY Pfad: ohne Sandbox braucht Linux kein Lesezeichen wie macOS.
  FlValue* adopt_folder(const std::string& path, std::string& error) const;

 private:
  std::string incoming_dir(std::string& error) const;
};

#endif  // RUNNER_STORAGE_H_
