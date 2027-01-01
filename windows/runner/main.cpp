// WHAT: Einstieg der Windows-App: reicht einen weiteren Aufruf an den laufenden Prozess weiter (`forward.h`), sonst Fenster und Flutter starten.
// WHY: COM im Haupt-Thread (STA): Dateidialog, Netzwerkliste und Leiste brauchen es.
#include <flutter/dart_project.h>
#include <windows.h>

#include "flutter_window.h"
#include "runner/forward.h"

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE, _In_ wchar_t*, _In_ int) {
  Launch launch = launch_from_command_line();
  if (forward_to_running(launch)) {
    return EXIT_SUCCESS;
  }
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  FlutterWindow window(project, std::move(launch));
  // WHY schmal und hoch: wie unter Linux; die Oberfläche ist für ein Handy-Format gebaut.
  if (!window.Create(L"SimpleShare", Win32Window::Point(10, 10), Win32Window::Size(480, 720))) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
