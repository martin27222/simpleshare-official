// WHAT: Datei- und Ordnerauswahl des Systems (`IFileOpenDialog`).
// WHY: der Dialog läuft modal mit eigener Nachrichtenschleife; Flutter zeichnet währenddessen weiter.
#ifndef RUNNER_FILE_DIALOG_H_
#define RUNNER_FILE_DIALOG_H_

#include <windows.h>

#include <optional>
#include <string>
#include <vector>

/// Gewählte Dateien; leer bei Abbruch.
std::vector<std::wstring> choose_files(HWND owner);
/// Gewählter Ordner, Start in [initial] (falls es ihn gibt); `nullopt` bei Abbruch.
std::optional<std::wstring> choose_folder(HWND owner, const std::optional<std::wstring>& initial);

#endif  // RUNNER_FILE_DIALOG_H_
