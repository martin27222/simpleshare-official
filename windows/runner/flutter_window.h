// WHAT: Hauptfenster: zeigt die Flutter-Ansicht und reicht Fenster-Nachrichten an die Brücke (`bridge.h`).
// WHY: Schließen verbirgt nur, solange das Leistensymbol da ist (dort lässt sich die App wieder öffnen und beenden); ohne Symbol beendet Schließen die App.
#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "runner/forward.h"
#include "win32_window.h"

class Bridge;

class FlutterWindow : public Win32Window {
 public:
  /// [launch]: Auftrag aus der Befehlszeile des ersten Prozesses.
  FlutterWindow(const flutter::DartProject& project, Launch launch);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  flutter::DartProject project_;
  Launch launch_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<Bridge> bridge_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
