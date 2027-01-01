// WHAT: Datei- und Schlüssel-Aufträge nacheinander auf EINEM Hilfs-Thread; die Antwort an Dart geht über das Hauptfenster auf dem Haupt-Thread zurück.
// WHY: große Dateien kopieren darf das Fenster nicht anhalten; ein einziger Thread hält die Reihenfolge (wie unter Linux und auf dem Mac).
#ifndef RUNNER_IO_H_
#define RUNNER_IO_H_

#include <flutter/encodable_value.h>
#include <flutter/method_result.h>
#include <windows.h>

#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

using Result = flutter::MethodResult<flutter::EncodableValue>;
/// Arbeit eines Auftrags: setzt bei Fehler [error] (siehe `args.h`), sonst Ergebnis.
using Body = std::function<flutter::EncodableValue(std::string& error)>;
/// Läuft danach auf dem Haupt-Thread: Ergebnis und Fehler (leer = ok).
using Then = std::function<void(flutter::EncodableValue, std::string)>;

class Io {
 public:
  /// [window] bekommt `kIoDone` (`messages.h`) und reicht es an [deliver] weiter.
  explicit Io(HWND window);
  ~Io();
  Io(const Io&) = delete;
  Io& operator=(const Io&) = delete;

  /// Führt [body] auf dem Hilfs-Thread aus und beantwortet [result] danach auf dem Haupt-Thread.
  void respond(std::shared_ptr<Result> result, Body body);
  /// Führt [body] auf dem Hilfs-Thread aus, danach [then] auf dem Haupt-Thread.
  void run(Body body, Then then);
  /// Für `kIoDone`: führt das fertige Ergebnis auf dem Haupt-Thread aus.
  static void deliver(LPARAM done);

 private:
  struct Job {
    Body body;
    Then then;
  };
  void work();

  HWND window_;
  std::mutex lock_;
  std::condition_variable wake_;
  std::deque<Job> jobs_;
  bool stop_ = false;
  std::thread thread_;
};

/// Führt [body] sofort aus und beantwortet [result] mit Ergebnis oder Fehler.
void reply(Result& result, const Body& body);
/// Beantwortet [result] mit Ergebnis bzw. Fehler [error] (leer = ok).
void answer(Result& result, flutter::EncodableValue value, const std::string& error);

#endif  // RUNNER_IO_H_
