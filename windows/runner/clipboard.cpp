// WHAT: Umsetzung von `clipboard.h`: Zwischenablage über die Win32-API.
// WHY: Zweck und Grenzen stehen einmal in `clipboard.h`.
#include "runner/clipboard.h"

#include <shellapi.h>

#include "runner/args.h"
#include "runner/messages.h"
#include "runner/text.h"

namespace {

/// Eine andere App kann die Ablage kurz offen halten → wenige Versuche.
bool open_board(HWND window) {
  for (int attempt = 0; attempt < 10; attempt++) {
    if (OpenClipboard(window)) {
      return true;
    }
    Sleep(20);
  }
  return false;
}

std::vector<std::wstring> dropped_paths(HDROP drop) {
  std::vector<std::wstring> paths;
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    const UINT length = DragQueryFileW(drop, i, nullptr, 0);
    std::wstring path(length + 1, L'\0');
    DragQueryFileW(drop, i, path.data(), length + 1);
    path.resize(length);
    paths.push_back(path);
  }
  return paths;
}

std::string board_text() {
  HANDLE data = GetClipboardData(CF_UNICODETEXT);
  const wchar_t* text = data == nullptr ? nullptr : static_cast<const wchar_t*>(GlobalLock(data));
  if (text == nullptr) {
    return std::string();
  }
  // WHY Länge begrenzen: eine fremde App muss den Text nicht mit Null abschließen.
  const size_t limit = GlobalSize(data) / sizeof(wchar_t);
  std::string out = to_utf8(std::wstring(text, wcsnlen(text, limit)));
  GlobalUnlock(data);
  return out;
}

/// Kopie von [bytes] als bewegliche Speicher für `SetClipboardData`.
HGLOBAL global_copy(const void* bytes, size_t size) {
  HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
  void* target = memory == nullptr ? nullptr : GlobalLock(memory);
  if (target == nullptr) {
    GlobalFree(memory);
    return nullptr;
  }
  memcpy(target, bytes, size);
  GlobalUnlock(memory);
  return memory;
}

/// Kennzeichen für Verlauf und Cloud-Zwischenablage (Windows 10 1809+).
void exclude_from_history() {
  const DWORD zero = 0;
  for (const wchar_t* name : {L"ExcludeClipboardContentFromMonitorProcessing",
                              L"CanIncludeInClipboardHistory", L"CanUploadToCloudClipboard"}) {
    HGLOBAL flag = global_copy(&zero, sizeof zero);
    if (flag != nullptr && SetClipboardData(RegisterClipboardFormatW(name), flag) == nullptr) {
      GlobalFree(flag);
    }
  }
}

}  // namespace

Clipboard::Content Clipboard::read(std::string& error) const {
  Content content;
  if (!open_board(window_)) {
    fail(error, win_error("Zwischenablage belegt"));
    return content;
  }
  HANDLE drop = GetClipboardData(CF_HDROP);
  if (drop != nullptr) {
    content.paths = dropped_paths(static_cast<HDROP>(drop));
  } else {
    content.text = board_text();
  }
  CloseClipboard();
  return content;
}

void Clipboard::set_text(const std::string& text, std::string& error) {
  const std::wstring wide = to_wide(text);
  HGLOBAL data = global_copy(wide.c_str(), (wide.size() + 1) * sizeof(wchar_t));
  if (data == nullptr) {
    fail(error, "Kein Speicher für die Zwischenablage");
    return;
  }
  if (!open_board(window_)) {
    GlobalFree(data);
    fail(error, win_error("Zwischenablage belegt"));
    return;
  }
  EmptyClipboard();
  if (SetClipboardData(CF_UNICODETEXT, data) == nullptr) {
    GlobalFree(data);
    fail(error, win_error("Zwischenablage nicht setzbar"));
  } else {
    exclude_from_history();
  }
  CloseClipboard();
  own_sequence_ = error.empty() ? GetClipboardSequenceNumber() : 0;
}

Clipboard::~Clipboard() {
  if (clear_pending_) {
    KillTimer(window_, kClipboardTimer);
    try_clear();
  }
}

void Clipboard::schedule_clear(UINT ms) {
  clear_pending_ = true;
  SetTimer(window_, kClipboardTimer, ms, nullptr);
}

void Clipboard::clear_now() {
  KillTimer(window_, kClipboardTimer);
  if (try_clear()) {
    clear_pending_ = false;
  } else {
    SetTimer(window_, kClipboardTimer, 1000, nullptr);
  }
}

bool Clipboard::try_clear() {
  // WHY Nummer vergleichen: hat ein anderes Programm die Ablage inzwischen neu gefüllt, bleibt
  // dessen Inhalt.
  if (own_sequence_ == 0 || GetClipboardSequenceNumber() != own_sequence_) {
    return true;
  }
  if (!open_board(window_)) {
    return false;
  }
  EmptyClipboard();
  CloseClipboard();
  own_sequence_ = 0;
  return true;
}
