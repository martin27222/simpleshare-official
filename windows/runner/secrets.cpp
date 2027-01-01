// WHAT: Umsetzung von `secrets.h`: DPAPI (`CryptProtectData`) und atomares Ersetzen der Datei.
// WHY: Zweck und Grenzen stehen einmal in `secrets.h`.
#include "runner/secrets.h"

#include <windows.h>
#include <dpapi.h>

#include <vector>

#include "runner/args.h"
#include "runner/text.h"

namespace {

/// WHY Name als Zusatz-Entropie: eine Datei, die unter einen anderen Namen kopiert wird, lässt
/// sich dort nicht öffnen (wie die AAD im Kern, PROTOCOL §3).
DATA_BLOB blob_of(const std::string& bytes) {
  DATA_BLOB blob;
  blob.cbData = static_cast<DWORD>(bytes.size());
  blob.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(bytes.data()));
  return blob;
}

std::string hex(const std::string& bytes) {
  static const char kDigits[] = "0123456789abcdef";
  std::string out;
  for (const unsigned char c : bytes) {
    out.push_back(kDigits[c >> 4]);
    out.push_back(kDigits[c & 0xF]);
  }
  return out;
}

/// Ganze Datei lesen.  `nullopt`, wenn es sie nicht gibt; sonst Fehler in [error].
std::optional<std::string> read_file(const std::wstring& path, std::string& error) {
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                            FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    if (GetLastError() != ERROR_FILE_NOT_FOUND) {
      fail(error, win_error("Schlüssel nicht lesbar"));
    }
    return std::nullopt;
  }
  LARGE_INTEGER size;
  // WHY Grenze: ein Eintrag ist wenige KB groß; mehr ist keiner von uns.
  const bool sized = GetFileSizeEx(file, &size) && size.QuadPart <= (1 << 20);
  std::string data(sized ? static_cast<size_t>(size.QuadPart) : 0, '\0');
  DWORD read = 0;
  const bool ok =
      sized && ReadFile(file, data.data(), static_cast<DWORD>(data.size()), &read, nullptr) &&
      read == data.size();
  CloseHandle(file);
  if (!ok) {
    fail(error, "Schlüssel nicht lesbar");
    return std::nullopt;
  }
  return data;
}

/// Erst Hilfsdatei schreiben und auf die Platte bringen, dann ersetzen: nie ein halber Eintrag.
void write_file(const std::wstring& path, const std::string& data, std::string& error) {
  const std::wstring part = path + L".part";
  HANDLE file = CreateFileW(part.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                            FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    fail(error, win_error("Schlüssel nicht speicherbar"));
    return;
  }
  DWORD written = 0;
  const bool ok = WriteFile(file, data.data(), static_cast<DWORD>(data.size()), &written, nullptr) &&
                  written == data.size() && FlushFileBuffers(file);
  CloseHandle(file);
  if (!ok || !MoveFileExW(part.c_str(), path.c_str(),
                          MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    fail(error, win_error("Schlüssel nicht speicherbar"));
    DeleteFileW(part.c_str());
  }
}

}  // namespace

std::wstring Secrets::file_of(const std::string& key, std::string& error) const {
  if (key.empty() || key.size() > 100) {
    fail(error, "Ungültiger Schlüsselname");
    return std::wstring();
  }
  if (!CreateDirectoryW(dir_.c_str(), nullptr) && GetLastError() != ERROR_ALREADY_EXISTS) {
    fail(error, win_error("Schlüssel-Ordner nicht nutzbar"));
    return std::wstring();
  }
  // WHY hex: jeder Name wird so ein gültiger Dateiname.
  return dir_ + L"\\" + to_wide(hex(key)) + L".dpapi";
}

std::optional<std::string> Secrets::read(const std::string& key, std::string& error) const {
  const std::wstring path = file_of(key, error);
  const std::optional<std::string> sealed =
      path.empty() ? std::nullopt : read_file(path, error);
  if (!sealed.has_value()) {
    return std::nullopt;
  }
  DATA_BLOB in = blob_of(*sealed);
  DATA_BLOB entropy = blob_of(key);
  DATA_BLOB out{};
  if (!CryptUnprotectData(&in, nullptr, &entropy, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN,
                          &out)) {
    fail(error, win_error("Schlüssel nicht zu öffnen"));
    return std::nullopt;
  }
  std::string value(reinterpret_cast<char*>(out.pbData), out.cbData);
  SecureZeroMemory(out.pbData, out.cbData);
  LocalFree(out.pbData);
  return value;
}

void Secrets::write(const std::string& key, const std::string& value, std::string& error) const {
  const std::wstring path = file_of(key, error);
  if (path.empty()) {
    return;
  }
  DATA_BLOB in = blob_of(value);
  DATA_BLOB entropy = blob_of(key);
  DATA_BLOB out{};
  if (!CryptProtectData(&in, L"SimpleShare", &entropy, nullptr, nullptr,
                        CRYPTPROTECT_UI_FORBIDDEN, &out)) {
    fail(error, win_error("Schlüssel nicht zu verschlüsseln"));
    return;
  }
  write_file(path, std::string(reinterpret_cast<char*>(out.pbData), out.cbData), error);
  LocalFree(out.pbData);
}

void Secrets::remove(const std::string& key, std::string& error) const {
  const std::wstring path = file_of(key, error);
  if (!path.empty() && !DeleteFileW(path.c_str()) && GetLastError() != ERROR_FILE_NOT_FOUND) {
    fail(error, win_error("Schlüssel nicht zu löschen"));
  }
}
