// WHAT: Umsetzung von `paths.h`: Pfade, Namen und Kopien über die Windows-API.
// WHY: Zweck und Grenzen stehen einmal in `paths.h`.
#include "runner/paths.h"

#include <objbase.h>
#include <shlobj.h>

#include <array>
#include <cwctype>

#include "runner/args.h"
#include "runner/text.h"

namespace {

constexpr wchar_t kLongPrefix[] = L"\\\\?\\";
constexpr wchar_t kLongUncPrefix[] = L"\\\\?\\UNC\\";

/// Gerätenamen von Windows; ein Name „CON.txt" öffnet das Gerät statt einer Datei.
bool device_name(const std::wstring& name) {
  std::wstring stem = name.substr(0, name.find(L'.'));
  while (!stem.empty() && stem.back() == L' ') {
    stem.pop_back();
  }
  for (wchar_t& c : stem) {
    c = static_cast<wchar_t>(std::towupper(c));
  }
  static const std::array<const wchar_t*, 6> kFixed = {L"CON", L"PRN", L"AUX",
                                                        L"NUL", L"CONIN$", L"CONOUT$"};
  for (const wchar_t* fixed : kFixed) {
    if (stem == fixed) {
      return true;
    }
  }
  // COM0–9, LPT0–9 sowie mit hochgestellter 1, 2, 3.
  const bool port = stem.size() == 4 && (stem.compare(0, 3, L"COM") == 0 ||
                                         stem.compare(0, 3, L"LPT") == 0);
  return port && (std::iswdigit(stem[3]) || stem[3] == L'\u00B9' || stem[3] == L'\u00B2' ||
                  stem[3] == L'\u00B3');
}

bool forbidden_char(wchar_t c) {
  return c < 0x20 || std::wstring(L"\\/:*?\"<>|").find(c) != std::wstring::npos;
}

}  // namespace

std::wstring real_path(const std::wstring& path) {
  if (path.empty()) {
    return std::wstring();
  }
  HANDLE handle = CreateFileW(path.c_str(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                              nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return std::wstring();
  }
  std::wstring out;
  // WHY Dateityp: ein Gerät (`CON`, `\\.\COM1`) hat keinen Pfad im Dateisystem.
  if (GetFileType(handle) == FILE_TYPE_DISK) {
    const DWORD size = GetFinalPathNameByHandleW(handle, nullptr, 0, FILE_NAME_NORMALIZED);
    if (size > 0) {
      out.resize(size);
      const DWORD written =
          GetFinalPathNameByHandleW(handle, out.data(), size, FILE_NAME_NORMALIZED);
      out.resize(written < size ? written : 0);
    }
  }
  CloseHandle(handle);
  return out;
}

std::wstring shown_path(const std::wstring& real) {
  if (real.compare(0, wcslen(kLongUncPrefix), kLongUncPrefix) == 0) {
    return L"\\\\" + real.substr(wcslen(kLongUncPrefix));
  }
  if (real.compare(0, wcslen(kLongPrefix), kLongPrefix) == 0) {
    return real.substr(wcslen(kLongPrefix));
  }
  return real;
}

bool is_dir(const std::wstring& path) {
  const DWORD attributes = GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

bool starts_with_folder(const std::wstring& text, const std::wstring& prefix) {
  return text.size() >= prefix.size() &&
         CompareStringOrdinal(text.data(), static_cast<int>(prefix.size()), prefix.data(),
                              static_cast<int>(prefix.size()), TRUE) == CSTR_EQUAL;
}

std::wstring last_part(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

bool plain_name(const std::wstring& name) {
  if (name.empty() || name == L"." || name == L".." || name.back() == L'.' ||
      name.back() == L' ') {
    return false;
  }
  for (const wchar_t c : name) {
    if (forbidden_char(c)) {
      return false;
    }
  }
  return !device_name(name);
}

std::wstring known_folder(REFKNOWNFOLDERID id) {
  PWSTR raw = nullptr;
  std::wstring out;
  if (SUCCEEDED(SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, nullptr, &raw))) {
    out = raw;
  }
  CoTaskMemFree(raw);
  return out;
}

std::wstring random_name() {
  GUID guid;
  if (FAILED(CoCreateGuid(&guid))) {
    return std::wstring();
  }
  wchar_t text[40];
  // `{xxxxxxxx-xxxx-…}` → nur die Hex-Zeichen.
  StringFromGUID2(guid, text, 40);
  std::wstring out;
  for (const wchar_t* c = text; *c != L'\0'; c++) {
    if (std::iswxdigit(*c)) {
      out.push_back(*c);
    }
  }
  return out;
}

bool copy_file(const std::wstring& from, const std::wstring& to, std::string& error) {
  if (CopyFileExW(from.c_str(), to.c_str(), nullptr, nullptr, nullptr, COPY_FILE_FAIL_IF_EXISTS)) {
    // WHY: die Kopie erbt „schreibgeschützt"; Dart könnte sie dann nach dem Einreihen nicht löschen.
    SetFileAttributesW(to.c_str(), FILE_ATTRIBUTE_NORMAL);
    return true;
  }
  const DWORD code = GetLastError();
  fail(error, "Kopieren gescheitert (Windows-Fehler " + std::to_string(code) + ")");
  // WHY löschen: bei vollem Speicher bliebe der angefangene Teil liegen.  Eine schon vorhandene
  // Datei ist nicht die eigene und bleibt.
  if (code != ERROR_FILE_EXISTS && code != ERROR_ALREADY_EXISTS) {
    DeleteFileW(to.c_str());
  }
  return false;
}

std::optional<std::string> mime_of(const std::wstring& name) {
  const size_t dot = name.rfind(L'.');
  if (dot == std::wstring::npos || dot == 0) {
    return std::nullopt;
  }
  wchar_t value[128];
  DWORD size = sizeof value;
  if (RegGetValueW(HKEY_CLASSES_ROOT, name.substr(dot).c_str(), L"Content Type", RRF_RT_REG_SZ,
                   nullptr, value, &size) != ERROR_SUCCESS) {
    return std::nullopt;
  }
  return to_utf8(value);
}

void mark_from_internet(const std::wstring& path) {
  // WHY: Windows warnt dann vor dem Öffnen (SmartScreen, geschützte Ansicht in Office) – wie bei
  // einer Datei aus dem Browser.  Ohne Erfolg (FAT/exFAT kennen keine Zusatz-Datenströme) bleibt
  // die Datei gültig, nur ohne Warnung (wie unter Linux).
  static const char kZone[] = "[ZoneTransfer]\r\nZoneId=3\r\n";
  HANDLE stream = CreateFileW((path + L":Zone.Identifier").c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (stream == INVALID_HANDLE_VALUE) {
    return;
  }
  DWORD written = 0;
  WriteFile(stream, kZone, static_cast<DWORD>(sizeof kZone - 1), &written, nullptr);
  CloseHandle(stream);
}
