// WHAT: Bausteine für Pfade unter Windows: echter Pfad, Ordner/Datei, Namensprüfung, Kopieren, Zufallsnamen, Kennzeichen „aus dem Internet".
// WHY: getrennt von `storage.h`, damit dort nur steht, WOHIN die App schreibt; hier steht, WIE.
#ifndef RUNNER_PATHS_H_
#define RUNNER_PATHS_H_

#include <windows.h>
#include <shtypes.h>

#include <optional>
#include <string>

/// Echter Pfad ohne Verweise (`..`, Verknüpfungen, Kurznamen) in der Form `\\?\C:\…`.
/// Leer, wenn es ihn nicht gibt oder er kein Dateisystem-Pfad ist (z. B. ein Gerät wie `CON`).
std::wstring real_path(const std::wstring& path);
/// Für den Nutzer lesbare Form eines echten Pfads (ohne `\\?\`).
std::wstring shown_path(const std::wstring& real);
bool is_dir(const std::wstring& path);
/// [text] beginnt mit [prefix], ohne Unterschied bei Groß/Klein (wie das Dateisystem).
bool starts_with_folder(const std::wstring& text, const std::wstring& prefix);
/// Letzter Teil eines Pfads (nach `\` oder `/`).
std::wstring last_part(const std::wstring& path);
/// [name] ist ein Name, kein Pfad, und unter Windows anlegbar (zweite Schranke neben Dart, D26).
bool plain_name(const std::wstring& name);
/// Bekannter Ordner des Systems (`FOLDERID_…`).  Leer bei Fehler.
std::wstring known_folder(REFKNOWNFOLDERID id);
/// Zufälliger Name aus 32 Hex-Zeichen.
std::wstring random_name();
/// Kopiert, ohne Vorhandenes zu überschreiben; Angefangenes wird bei Fehler gelöscht.
bool copy_file(const std::wstring& from, const std::wstring& to, std::string& error);
/// MIME-Typ laut Registry zur Endung von [name].
std::optional<std::string> mime_of(const std::wstring& name);
/// Kennzeichnet [path] als „aus dem Internet" (Zone.Identifier), wie ein Browser.
void mark_from_internet(const std::wstring& path);

#endif  // RUNNER_PATHS_H_
