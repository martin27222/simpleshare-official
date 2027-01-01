// WHAT: Umsetzung von `flutter_window.h`: Flutter-Ansicht, Brücke, Schließen und Nachrichten.
// WHY: Zweck und Grenzen stehen einmal in `flutter_window.h`.  Gerüst aus `flutter create`.
#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "runner/bridge.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project, Launch launch)
    : project_(project), launch_(std::move(launch)) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  RECT frame = GetClientArea();
  // Größe = Fenster, sonst baut Flutter beim Start die Fläche unnötig neu.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  bridge_ = std::make_unique<Bridge>(GetHandle(), flutter_controller_->engine()->messenger());
  // Dateien oder `--send-clipboard` des ersten Aufrufs: die Brücke hält sie, bis Dart bereit ist.
  if (launch_.send_clipboard || !launch_.paths.empty()) {
    bridge_->launch(launch_);
  }
  // Fenster erst mit dem ersten Bild zeigen (vorher wäre es leer).
  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });
  // Das erste Bild kann schon fertig sein, bevor der Aufruf oben steht → eines anfordern.
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::OnDestroy() {
  // WHY zuerst: die Brücke hält den Kanal der Engine.
  bridge_ = nullptr;
  flutter_controller_ = nullptr;
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT const message, WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) {
      return *result;
    }
  }
  if (bridge_) {
    std::optional<LRESULT> handled = bridge_->handle_message(message, wparam, lparam);
    if (handled) {
      return *handled;
    }
  }
  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_CLOSE:
      if (bridge_ && bridge_->tray_visible()) {
        ShowWindow(hwnd, SW_HIDE);
        return 0;
      }
      break;
    default:
      break;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
