// WHAT: Geheimnisse (Schlüssel, App-Passwort) im Schlüsselbund des Systems (Secret Service, unter GNOME: GNOME Keyring).
// WHY: auf der Platte verschlüsselt mit dem Anmeldepasswort, statt als Datei.  Fehler setzen [error] (siehe `args.h`).
#ifndef RUNNER_SECRETS_H_
#define RUNNER_SECRETS_H_

#include <optional>
#include <string>

class Secrets {
 public:
  std::optional<std::string> read(const std::string& key, std::string& error) const;
  void write(const std::string& key, const std::string& value, std::string& error) const;
  void remove(const std::string& key, std::string& error) const;
};

#endif  // RUNNER_SECRETS_H_
