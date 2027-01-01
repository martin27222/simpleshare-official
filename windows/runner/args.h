// WHAT: Argumente eines Auftrags aus Dart streng lesen: fehlt eines oder hat es den falschen Typ, setzt das Lesen [error] (nur den ersten Fehler) → der Auftrag scheitert (fail fast).
// WHY: Fehlertext statt C++-Ausnahme, wie unter Linux (`linux/runner/args.h`): ein Muster für beide C++-Seiten.
#ifndef RUNNER_ARGS_H_
#define RUNNER_ARGS_H_

#include <flutter/encodable_value.h>

#include <cstdint>
#include <optional>
#include <string>

using flutter::EncodableMap;
using flutter::EncodableValue;

/// Setzt [error] auf [message], falls dort noch kein früherer Fehler steht.
void fail(std::string& error, const std::string& message);

/// `nullptr` bei Fehler (auch wenn [args] selbst keine Map ist).
const EncodableMap* need_map(const EncodableValue* args, const char* name, std::string& error);
/// Die Map der Argumente selbst.
const EncodableMap* as_map(const EncodableValue* args, std::string& error);
std::string need_string(const EncodableMap* args, const char* name, std::string& error);
int64_t need_int(const EncodableMap* args, const char* name, std::string& error);
/// `null` oder fehlend → leer; anderer Typ als Text → Fehler.
std::optional<std::string> optional_string(const EncodableMap* args, const char* name,
                                           std::string& error);

#endif  // RUNNER_ARGS_H_
