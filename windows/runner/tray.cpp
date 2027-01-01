// WHAT: Umsetzung von `tray.h`: `Shell_NotifyIconW` mit Menü und Sprechblase.
// WHY: Zweck und Grenzen stehen einmal in `tray.h`.
#include "runner/tray.h"

#include <shellapi.h>

#include "resource.h"
#include "runner/messages.h"
#include "runner/text.h"

namespace {

constexpr UINT kIconId = 1;
enum MenuItem : UINT { kOpen = 1, kSendClipboard, kSendFile, kSyncNow, kQuit };

/// Kürzt auf die feste Länge der Felder von `NOTIFYICONDATAW`.
template <size_t N>
void copy_into(wchar_t (&target)[N], const std::string& text) {
  wcsncpy_s(target, to_wide(text).c_str(), _TRUNCATE);
}

}  // namespace

Tray::Tray(HWND window, Actions actions)
    : window_(window),
      actions_(std::move(actions)),
      // WHY: Explorer startet neu (Absturz, Update) → alle Symbole sind weg und müssen neu hinein.
      taskbar_created_(RegisterWindowMessageW(L"TaskbarCreated")) {
  add();
}

Tray::~Tray() {
  if (added_) {
    NOTIFYICONDATAW data = base();
    Shell_NotifyIconW(NIM_DELETE, &data);
  }
}

NOTIFYICONDATAW Tray::base() const {
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof data;
  data.hWnd = window_;
  data.uID = kIconId;
  return data;
}

void Tray::add() {
  NOTIFYICONDATAW data = base();
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayEvent;
  data.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcsncpy_s(data.szTip, L"SimpleShare", _TRUNCATE);
  // WHY erst ändern: Windows meldet `TaskbarCreated` auch bei DPI-Wechsel, das Symbol gibt es
  // dann noch und `NIM_ADD` schlüge fehl.
  added_ = Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE || Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  data.uVersion = NOTIFYICON_VERSION_4;
  if (added_) {
    Shell_NotifyIconW(NIM_SETVERSION, &data);
  }
}

void Tray::install(const Labels& labels) {
  labels_ = labels;
  menu_ready_ = true;
}

void Tray::show_menu() {
  if (!menu_ready_) {
    return;
  }
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kOpen, to_wide(labels_.open).c_str());
  AppendMenuW(menu, MF_STRING, kSendClipboard, to_wide(labels_.send_clipboard).c_str());
  AppendMenuW(menu, MF_STRING, kSendFile, to_wide(labels_.send_file).c_str());
  AppendMenuW(menu, MF_STRING, kSyncNow, to_wide(labels_.sync_now).c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kQuit, to_wide(labels_.quit).c_str());
  POINT at;
  GetCursorPos(&at);
  // WHY Vordergrund: sonst schließt das Menü nicht, wenn daneben geklickt wird (Win32-Eigenheit).
  SetForegroundWindow(window_);
  const UINT chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, at.x,
                                     at.y, 0, window_, nullptr);
  PostMessageW(window_, WM_NULL, 0, 0);
  DestroyMenu(menu);
  switch (chosen) {
    case kOpen: actions_.open(); break;
    case kSendClipboard: actions_.send_clipboard(); break;
    case kSendFile: actions_.send_file(); break;
    case kSyncNow: actions_.sync_now(); break;
    case kQuit: actions_.quit(); break;
    default: break;
  }
}

void Tray::show_notice(const std::string& key, const std::string& title, const std::string& text,
                       const std::string& action, const std::optional<std::string>& item_id) {
  NOTIFYICONDATAW data = base();
  data.uFlags = NIF_INFO;
  copy_into(data.szInfoTitle, title);
  copy_into(data.szInfo, text);
  data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON;
  if (Shell_NotifyIconW(NIM_MODIFY, &data)) {
    ++notices_since_click_;
    notice_key_ = key;
    notice_action_ = action;
    notice_item_ = item_id.value_or(std::string());
  }
}

void Tray::cancel_notice(const std::string& key) {
  if (key != notice_key_) {
    return;
  }
  // Leerer Text nimmt die Sprechblase weg.
  NOTIFYICONDATAW data = base();
  data.uFlags = NIF_INFO;
  Shell_NotifyIconW(NIM_MODIFY, &data);
  notice_key_.clear();
  notices_since_click_ = 0;
}

bool Tray::handle(UINT message, WPARAM, LPARAM lparam) {
  if (message == taskbar_created_) {
    add();
    return true;
  }
  if (message != kTrayEvent) {
    return false;
  }
  // NOTIFYICON_VERSION_4: Ereignis im unteren Wort von lParam.
  switch (LOWORD(lparam)) {
    case NIN_SELECT:
    case NIN_KEYSELECT:
      actions_.open();
      break;
    case WM_CONTEXTMENU:
      show_menu();
      break;
    case NIN_BALLOONUSERCLICK:
      // WHY nur bei einer: Windows reiht Sprechblasen ein und meldet nicht, welche geklickt wurde;
      // bei mehreren gehört die gemerkte Aktion vielleicht zu einer anderen → nur die App öffnen.
      if (notices_since_click_ == 1 && !notice_key_.empty()) {
        actions_.notice(notice_action_, notice_item_);
      } else {
        actions_.open();
      }
      notice_key_.clear();
      notices_since_click_ = 0;
      break;
    default:
      break;
  }
  return true;
}
