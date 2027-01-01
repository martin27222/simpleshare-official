cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Neue Datei hier eintragen (README_plattform.md).
add_executable(${BINARY_NAME} WIN32
  "main.cpp"
  "flutter_window.cpp"
  "win32_window.cpp"
  "args.cpp"
  "bridge.cpp"
  "bridge_calls.cpp"
  "clipboard.cpp"
  "file_dialog.cpp"
  "forward.cpp"
  "io.cpp"
  "network_watch.cpp"
  "paths.cpp"
  "secrets.cpp"
  "storage.cpp"
  "text.cpp"
  "tray.cpp"
  "wifi_info.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

apply_standard_settings(${BINARY_NAME})
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_17)

target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")
# Windows-Makros, die mit der C++-Bibliothek kollidieren (min/max), und schlanke windows.h.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX" "WIN32_LEAN_AND_MEAN")

target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
# dwmapi: Fensterrahmen | shell32: Leiste, Drop | crypt32: DPAPI | iphlpapi, ws2_32: Adressen |
# wlanapi: WLAN | ole32: COM | shlwapi: Pfade
target_link_libraries(${BINARY_NAME} PRIVATE dwmapi shell32 crypt32 iphlpapi ws2_32 wlanapi ole32
                      shlwapi)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

add_dependencies(${BINARY_NAME} flutter_assemble)
