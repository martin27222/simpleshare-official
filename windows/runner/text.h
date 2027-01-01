// WHAT: Text zwischen UTF-8 (Dart, Kanal) und UTF-16 (Windows-API) wandeln.
// WHY: Ungültiges UTF-16 (einzelne Ersatzhälften in Dateinamen) wird zu U+FFFD statt zu einem leeren Text; sonst scheiterte Teilen still.
#ifndef RUNNER_TEXT_H_
#define RUNNER_TEXT_H_

#include <string>

std::string to_utf8(const std::wstring& wide);
std::wstring to_wide(const std::string& utf8);
/// [bytes] ist gültiges UTF-8 ohne Null-Zeichen.
bool valid_utf8(const std::string& bytes);
/// Letzte Fehlermeldung von Windows (`GetLastError`) als Zahl, nie mit Pfaden oder Inhalten.
std::string win_error(const char* what);

#endif  // RUNNER_TEXT_H_
