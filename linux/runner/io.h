// WHAT: Datei- und Schlüsselbund-Aufträge nacheinander auf EINEM Hilfs-Thread; die Antwort an Dart geht auf dem Haupt-Thread zurück.
// WHY: große Dateien kopieren darf das Fenster nicht anhalten; ein einziger Thread hält die Reihenfolge (wie die Warteschlange auf dem Mac).
#ifndef RUNNER_IO_H_
#define RUNNER_IO_H_

#include <flutter_linux/flutter_linux.h>

#include <functional>
#include <string>

/// Ein Auftrag: liefert das Ergebnis (`nullptr` = null) oder setzt [error] (siehe `args.h`).
using Body = std::function<FlValue*(std::string& error)>;

class Io {
 public:
  Io();
  ~Io();
  Io(const Io&) = delete;
  Io& operator=(const Io&) = delete;

  /// Führt [body] auf dem Hilfs-Thread aus und beantwortet [call] mit Ergebnis oder Fehler.
  void respond(FlMethodCall* call, Body body);

  /// Führt [body] auf dem Hilfs-Thread aus, danach [then] mit dem Ergebnis auf dem Haupt-Thread.
  void run(Body body, std::function<void(FlValue*)> then);

 private:
  GThreadPool* pool_;
};

/// Führt [body] sofort aus und beantwortet [call] mit Ergebnis oder Fehler.
void reply(FlMethodCall* call, const Body& body);

/// Beantwortet [call] mit Fehler [message].
void reply_error(FlMethodCall* call, const std::string& message);

#endif  // RUNNER_IO_H_
