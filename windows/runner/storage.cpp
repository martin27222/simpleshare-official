// WHAT: Umsetzung von `storage.h`: Dateien zwischen Windows und dem App-Ordner bewegen.
// WHY: Zweck und Grenzen stehen einmal in `storage.h`; Bausteine in `paths.h`.
#include "runner/storage.h"

#include <windows.h>
#include <knownfolders.h>
#include <shlobj.h>
#include <shlwapi.h>

#include "runner/args.h"
#include "runner/paths.h"
#include "runner/text.h"

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;

namespace {

/// `%LOCALAPPDATA%\SimpleShare\<sub>`, angelegt.  Leer bei Fehler.
std::wstring own_dir(const wchar_t* sub, std::string& error) {
  const std::wstring base = known_folder(FOLDERID_LocalAppData);
  if (base.empty()) {
    fail(error, "Kein Ordner für App-Daten");
    return std::wstring();
  }
  const std::wstring dir = base + L"\\SimpleShare\\" + sub;
  const int made = SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
  if ((made != ERROR_SUCCESS && made != ERROR_ALREADY_EXISTS && made != ERROR_FILE_EXISTS) ||
      !is_dir(dir)) {
    fail(error, "Ordner nicht nutzbar (Windows-Fehler " + std::to_string(made) + ")");
    return std::wstring();
  }
  return dir;
}

/// „bild.jpg", „bild (2).jpg", … – begrenzt, damit die Suche endet.
std::wstring candidate(const std::wstring& name, int number) {
  if (number == 1) {
    return name;
  }
  const size_t dot = name.rfind(L'.');
  const bool has_ext = dot != std::wstring::npos && dot > 0;
  const std::wstring stem = has_ext ? name.substr(0, dot) : name;
  const std::wstring ext = has_ext ? name.substr(dot) : std::wstring();
  return stem + L" (" + std::to_wstring(number) + L")" + ext;
}

/// Erst unter Hilfsnamen kopieren, dann umbenennen: nie eine halbe Datei unter dem richtigen
/// Namen, und das Umbenennen überschreibt nichts (`MoveFileExW` ohne `REPLACE_EXISTING`).
void place(const std::wstring& source, const std::wstring& dir, const std::wstring& name,
           std::string& error) {
  const std::wstring part = dir + L"\\~" + random_name() + L".simpleshare-part";
  if (!copy_file(source, part, error)) {
    return;
  }
  mark_from_internet(part);
  for (int number = 1; number <= 999; number++) {
    const std::wstring destination = dir + L"\\" + candidate(name, number);
    if (MoveFileExW(part.c_str(), destination.c_str(), MOVEFILE_WRITE_THROUGH)) {
      return;
    }
    const DWORD code = GetLastError();
    if (code != ERROR_ALREADY_EXISTS && code != ERROR_FILE_EXISTS) {
      fail(error, "Speichern gescheitert (Windows-Fehler " + std::to_string(code) + ")");
      DeleteFileW(part.c_str());
      return;
    }
  }
  DeleteFileW(part.c_str());
  fail(error, "Kein freier Dateiname");
}

/// Ein vorhandener Ordner, als echter Pfad.  Leer bei Fehler.
std::wstring existing_dir(const std::wstring& path, std::string& error) {
  const std::wstring dir = real_path(path);
  if (dir.empty() || !is_dir(dir)) {
    fail(error, "Ordner fehlt oder ist nicht mehr auffindbar");
    return std::wstring();
  }
  return dir;
}

/// Zielordner zu [target] (zweite Schranke neben Dart: nur Downloads oder ein absoluter Ordner).
std::wstring target_dir(const std::string& target, const std::optional<std::string>& folder,
                        std::string& error) {
  if (target == "downloads") {
    const std::wstring downloads = known_folder(FOLDERID_Downloads);
    if (downloads.empty()) {
      fail(error, "Kein Downloads-Ordner eingerichtet");
      return std::wstring();
    }
    return existing_dir(downloads, error);
  }
  if (target == "folder") {
    const std::wstring wide = folder.has_value() ? to_wide(*folder) : std::wstring();
    if (wide.empty() || PathIsRelativeW(wide.c_str())) {
      fail(error, "Ordner fehlt");
      return std::wstring();
    }
    return existing_dir(wide, error);
  }
  // `gallery`: gibt es unter Windows nicht (PLAN D31).
  fail(error, "Unbekanntes Ziel " + target);
  return std::wstring();
}

}  // namespace

std::wstring Storage::files_dir(std::string& error) const {
  return own_dir(L"Data", error);
}

std::wstring Storage::cache_dir(std::string& error) const {
  return own_dir(L"Cache", error);
}

std::wstring Storage::incoming_dir(std::string& error) const {
  const std::wstring cache = cache_dir(error);
  if (cache.empty()) {
    return std::wstring();
  }
  const std::wstring dir = cache + L"\\incoming";
  if (!CreateDirectoryW(dir.c_str(), nullptr) && GetLastError() != ERROR_ALREADY_EXISTS) {
    fail(error, win_error("Zwischenordner nicht nutzbar"));
    return std::wstring();
  }
  return dir;
}

void Storage::clear_incoming() const {
  std::string error;
  const std::wstring dir = incoming_dir(error);
  if (dir.empty()) {
    return;
  }
  WIN32_FIND_DATAW entry;
  HANDLE listing = FindFirstFileW((dir + L"\\*").c_str(), &entry);
  if (listing == INVALID_HANDLE_VALUE) {
    return;
  }
  // Der Ordner enthält nur flache Kopien (siehe [copy_in]).
  do {
    if ((entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      DeleteFileW((dir + L"\\" + entry.cFileName).c_str());
    }
  } while (FindNextFileW(listing, &entry));
  FindClose(listing);
}

EncodableValue Storage::copy_in(const std::wstring& path) const {
  const std::wstring source = real_path(path);
  if (source.empty() || is_dir(source)) {
    return EncodableValue();
  }
  std::string error;
  const std::wstring dir = incoming_dir(error);
  const std::wstring target = dir + L"\\" + random_name();
  if (dir.empty() || !copy_file(source, target, error)) {
    return EncodableValue();
  }
  const std::wstring name = last_part(path);
  EncodableMap file{{EncodableValue("path"), EncodableValue(to_utf8(target))},
                    {EncodableValue("name"), EncodableValue(to_utf8(name))}};
  const std::optional<std::string> mime = mime_of(name);
  if (mime.has_value()) {
    file[EncodableValue("mime")] = EncodableValue(*mime);
  }
  return EncodableValue(file);
}

void Storage::save(const std::string& path, const std::string& name, const std::string& target,
                   const std::optional<std::string>& folder, std::string& error) const {
  // Zweite Schranke neben Dart: nur Dateien aus dem eigenen Bereich verlassen die App so.
  const std::wstring source = real_path(to_wide(path));
  const std::wstring files = real_path(files_dir(error));
  const std::wstring cache = real_path(cache_dir(error));
  const bool own = !source.empty() && !files.empty() && !cache.empty() &&
                   (starts_with_folder(source, files + L"\\") ||
                    starts_with_folder(source, cache + L"\\"));
  if (!own) {
    fail(error, "Quelle liegt nicht im App-Ordner");
    return;
  }
  const std::wstring wide_name = to_wide(name);
  if (!valid_utf8(name) || !plain_name(wide_name)) {
    fail(error, "Unerlaubter Dateiname");
    return;
  }
  const std::wstring dir = target_dir(target, folder, error);
  if (!dir.empty()) {
    place(source, dir, wide_name, error);
  }
}

EncodableValue Storage::adopt_folder(const std::wstring& path, std::string& error) const {
  const std::wstring dir = existing_dir(path, error);
  if (dir.empty()) {
    return EncodableValue();
  }
  const std::wstring shown = shown_path(dir);
  const std::wstring label = last_part(shown);
  return EncodableValue(EncodableMap{
      {EncodableValue("folder"), EncodableValue(to_utf8(shown))},
      {EncodableValue("label"), EncodableValue(to_utf8(label.empty() ? shown : label))}});
}

EncodableMap copy_paths(const Storage& storage, const std::vector<std::wstring>& paths) {
  EncodableList files;
  int skipped = 0;
  for (const std::wstring& path : paths) {
    EncodableValue file = storage.copy_in(path);
    if (std::holds_alternative<std::monostate>(file)) {
      ++skipped;
    } else {
      files.push_back(std::move(file));
    }
  }
  return EncodableMap{{EncodableValue("files"), EncodableValue(std::move(files))},
                      {EncodableValue("skipped"), EncodableValue(skipped)}};
}
