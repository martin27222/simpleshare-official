// WHAT: Umsetzung von `forward.h`: benannte Sperre, Suche des Hauptfensters, `WM_COPYDATA`.
// WHY: Zweck und Grenzen stehen einmal in `forward.h`.
#include "runner/forward.h"

#include <shellapi.h>

#include "runner/messages.h"

const wchar_t kMainWindowClass[] = L"SimpleShareMainWindow";

namespace {

constexpr wchar_t kLock[] = L"Local\\SimpleShare-single-instance";
constexpr wchar_t kClipboardFlag[] = L"--send-clipboard";
/// WHY Grenze: der Auftrag kommt von einem fremden Prozess; mehr als 1 MB Pfade gibt es nicht.
constexpr DWORD kMaxBytes = 1 << 20;

std::wstring absolute(const std::wstring& path) {
  const DWORD size = GetFullPathNameW(path.c_str(), 0, nullptr, nullptr);
  if (size == 0) {
    return std::wstring();
  }
  std::wstring out(size, L'\0');
  const DWORD written = GetFullPathNameW(path.c_str(), size, out.data(), nullptr);
  out.resize(written < size ? written : 0);
  return out;
}

/// Form: Merkmal ('C' = Zwischenablage, '-' = nein), dann je Pfad ein `\0` und der Pfad.
std::wstring encode(const Launch& launch) {
  std::wstring text(1, launch.send_clipboard ? L'C' : L'-');
  for (const std::wstring& path : launch.paths) {
    text.push_back(L'\0');
    text += path;
  }
  return text;
}

bool send(HWND window, const Launch& launch) {
  DWORD process = 0;
  GetWindowThreadProcessId(window, &process);
  // WHY: nur der Prozess im Vordergrund darf ihn weitergeben; sonst bliebe das Fenster hinten.
  AllowSetForegroundWindow(process);
  const std::wstring text = encode(launch);
  COPYDATASTRUCT data{kForwardTag, static_cast<DWORD>(text.size() * sizeof(wchar_t)),
                      const_cast<wchar_t*>(text.data())};
  DWORD_PTR answer = 0;
  return SendMessageTimeoutW(window, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
                             SMTO_ABORTIFHUNG, 5000, &answer) != 0;
}

}  // namespace

Launch launch_from_command_line() {
  Launch launch;
  int count = 0;
  LPWSTR* args = CommandLineToArgvW(GetCommandLineW(), &count);
  for (int i = 1; args != nullptr && i < count; i++) {
    const std::wstring arg = args[i];
    if (arg == kClipboardFlag) {
      launch.send_clipboard = true;
    } else if (!arg.empty() && arg.compare(0, 2, L"--") != 0) {
      const std::wstring path = absolute(arg);
      if (!path.empty()) {
        launch.paths.push_back(path);
      }
    }
  }
  LocalFree(args);
  return launch;
}

bool forward_to_running(const Launch& launch) {
  // WHY nie geschlossen: die Sperre gilt, solange dieser Prozess läuft.
  HANDLE lock = CreateMutexW(nullptr, FALSE, kLock);
  if (lock == nullptr) {
    return false;
  }
  // Bis 10 s: der andere startet gerade (Fenster fehlt noch) oder endet gerade (Sperre frei).
  for (int attempt = 0; attempt < 100; attempt++) {
    const DWORD waited = WaitForSingleObject(lock, 0);
    if (waited == WAIT_OBJECT_0 || waited == WAIT_ABANDONED) {
      return false;
    }
    HWND running = FindWindowW(kMainWindowClass, nullptr);
    if (running != nullptr && send(running, launch)) {
      return true;
    }
    Sleep(100);
  }
  // WHY trotzdem enden: lieber kein Start als ein zweiter Sync auf denselben Daten.
  return true;
}

bool read_forwarded(const COPYDATASTRUCT& data, Launch& launch) {
  if (data.dwData != kForwardTag || data.lpData == nullptr || data.cbData < sizeof(wchar_t) ||
      data.cbData > kMaxBytes || data.cbData % sizeof(wchar_t) != 0) {
    return false;
  }
  const std::wstring text(static_cast<const wchar_t*>(data.lpData), data.cbData / sizeof(wchar_t));
  launch.send_clipboard = text[0] == L'C';
  size_t start = 1;
  while (start < text.size()) {
    const size_t end = text.find(L'\0', start + 1);
    const std::wstring path = text.substr(start + 1, end == std::wstring::npos ? std::wstring::npos
                                                                                : end - start - 1);
    if (!path.empty()) {
      launch.paths.push_back(path);
    }
    start = end == std::wstring::npos ? text.size() : end;
  }
  return true;
}
