// WHAT: Geheimnisse (Schlüssel, App-Passwort) je Eintrag als Datei im App-Ordner, verschlüsselt mit DPAPI (nur dieser Windows-Nutzer kann sie öffnen).
// WHY: DPAPI statt Anmeldeinformationsverwaltung, dort passen nur 2,5 KB je Eintrag; DPAPI schützt beide gleich (Schlüssel aus der Anmeldung des Nutzers).
#ifndef RUNNER_SECRETS_H_
#define RUNNER_SECRETS_H_

#include <optional>
#include <string>

class Secrets {
 public:
  /// [dir]: eigener Ordner im App-Ordner (wird angelegt).
  explicit Secrets(std::wstring dir) : dir_(std::move(dir)) {}

  /// `nullopt`, wenn es den Eintrag nicht gibt.  Ein Eintrag, der sich nicht öffnen lässt
  /// (anderer Nutzer, beschädigt), ist ein Fehler – nie „nichts da".
  std::optional<std::string> read(const std::string& key, std::string& error) const;
  void write(const std::string& key, const std::string& value, std::string& error) const;
  /// Fehlt der Eintrag schon, ist das kein Fehler.
  void remove(const std::string& key, std::string& error) const;

 private:
  std::wstring file_of(const std::string& key, std::string& error) const;
  std::wstring dir_;
};

#endif  // RUNNER_SECRETS_H_
