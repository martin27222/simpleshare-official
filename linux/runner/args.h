// WHAT: Argumente eines Auftrags aus Dart streng lesen: fehlt eines oder hat es den falschen Typ, setzt das Lesen [error] (nur den ersten Fehler) → der Auftrag scheitert (fail fast).
// WHY: Fehlertext statt C++-Ausnahme: `libflutter_linux_gtk.so` bringt eine eigene `_Unwind_RaiseException` mit; Ausnahmen beenden die App dann sofort (gemessen, gdb).
#ifndef RUNNER_ARGS_H_
#define RUNNER_ARGS_H_

#include <flutter_linux/flutter_linux.h>

#include <cstdint>
#include <optional>
#include <string>

/// Setzt [error] auf [message], falls dort noch kein früherer Fehler steht.
void fail(std::string& error, const std::string& message);

std::string need_string(FlValue* args, const char* name, std::string& error);
int64_t need_int(FlValue* args, const char* name, std::string& error);
/// `nullptr` bei Fehler.
FlValue* need_map(FlValue* args, const char* name, std::string& error);
/// `null` oder fehlend → leer; anderer Typ als Text → Fehler.
std::optional<std::string> optional_string(FlValue* args, const char* name, std::string& error);

#endif  // RUNNER_ARGS_H_
