// WHAT: Dateien zwischen Windows und dem App-Ordner bewegen: Geteiltes hereinkopieren, Empfangenes in Downloads oder einen gewählten Ordner schreiben (PLAN D11).
// WHY: alles über diese Datei: nach außen schreibt die App nur hier, und nur in `Downloads` oder einen Ordner, den der Nutzer selbst gewählt hat.  Fehler setzen [error] (siehe `args.h`).
#ifndef RUNNER_STORAGE_H_
#define RUNNER_STORAGE_H_

#include <flutter/encodable_value.h>

#include <optional>
#include <string>
#include <vector>

class Storage {
 public:
  /// App-Datenordner (`%LOCALAPPDATA%\SimpleShare\Data`; Rechte erbt er von dort: nur der
  /// angemeldete Nutzer, System und Administratoren).
  std::wstring files_dir(std::string& error) const;
  /// Zwischenspeicher (`%LOCALAPPDATA%\SimpleShare\Cache`).
  std::wstring cache_dir(std::string& error) const;
  /// Reste eines früheren Laufs (Kopien, die Dart nie abgeholt hat).
  void clear_incoming() const;
  /// Kopiert die Datei unter [path] in den Zwischenordner → `{path, name, mime?}`.
  /// Leer (`monostate`), wenn sie keine lesbare einfache Datei ist (Ordner, Gerät, kein Zugriff).
  flutter::EncodableValue copy_in(const std::wstring& path) const;
  /// [target]: `downloads` oder `folder` (dann mit [folder]).
  /// Überschreibt nie: bei Namensgleichheit entsteht „name (2).ext".
  void save(const std::string& path, const std::string& name, const std::string& target,
            const std::optional<std::string>& folder, std::string& error) const;
  /// Kennung + Anzeigename eines gewählten Zielordners.  Die Kennung ist der absolute Pfad.
  flutter::EncodableValue adopt_folder(const std::wstring& path, std::string& error) const;

 private:
  std::wstring incoming_dir(std::string& error) const;
};

/// Kopien von [paths] für Dart: `{files: [IncomingFile], skipped: Anzahl}`.  Ordner, Gesperrtes
/// und zu lange Pfade fehlen in `files` und zählen in `skipped` (Dart meldet sie).
flutter::EncodableMap copy_paths(const Storage& storage, const std::vector<std::wstring>& paths);

#endif  // RUNNER_STORAGE_H_
