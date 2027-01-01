// WHAT: Umsetzung von `text.h`: UTF-8 ↔ UTF-16 und Fehlertexte von Windows.
// WHY: Zweck und Grenzen stehen einmal in `text.h`; hier nur die Aufrufe der Windows-API.
#include "runner/text.h"

#include <windows.h>

std::string to_utf8(const std::wstring& wide) {
  if (wide.empty()) {
    return std::string();
  }
  // WHY ohne WC_ERR_INVALID_CHARS: einzelne Ersatzhälften werden so zu U+FFFD.
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                                       nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), out.data(), size,
                      nullptr, nullptr);
  return out;
}

std::wstring to_wide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int size =
      MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring out(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), out.data(), size);
  return out;
}

bool valid_utf8(const std::string& bytes) {
  if (bytes.find('\0') != std::string::npos) {
    return false;
  }
  return bytes.empty() || MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, bytes.data(),
                                              static_cast<int>(bytes.size()), nullptr, 0) > 0;
}

std::string win_error(const char* what) {
  const DWORD code = GetLastError();  // WHY zuerst: jeder weitere Aufruf darf den Wert ändern.
  return std::string(what) + " (Windows-Fehler " + std::to_string(code) + ")";
}
