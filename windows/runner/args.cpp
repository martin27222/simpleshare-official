// WHAT: Umsetzung von `args.h`: Argumente eines Auftrags aus Dart streng lesen.
// WHY: Zweck und Grenzen stehen einmal in `args.h`.
#include "runner/args.h"

namespace {

const EncodableValue* find(const EncodableMap* args, const char* name) {
  if (args == nullptr) {
    return nullptr;
  }
  const auto it = args->find(EncodableValue(std::string(name)));
  return it == args->end() ? nullptr : &it->second;
}

}  // namespace

void fail(std::string& error, const std::string& message) {
  if (error.empty()) {
    error = message;
  }
}

const EncodableMap* as_map(const EncodableValue* args, std::string& error) {
  const EncodableMap* map = args == nullptr ? nullptr : std::get_if<EncodableMap>(args);
  if (map == nullptr) {
    fail(error, "Argumente fehlen");
  }
  return map;
}

const EncodableMap* need_map(const EncodableValue* args, const char* name, std::string& error) {
  const EncodableValue* value = find(as_map(args, error), name);
  const EncodableMap* map = value == nullptr ? nullptr : std::get_if<EncodableMap>(value);
  if (map == nullptr) {
    fail(error, std::string("Feld ") + name + ": Objekt erwartet");
  }
  return map;
}

std::string need_string(const EncodableMap* args, const char* name, std::string& error) {
  const EncodableValue* value = find(args, name);
  const std::string* text = value == nullptr ? nullptr : std::get_if<std::string>(value);
  if (text == nullptr) {
    fail(error, std::string("Feld ") + name + ": Text erwartet");
    return std::string();
  }
  return *text;
}

int64_t need_int(const EncodableMap* args, const char* name, std::string& error) {
  const EncodableValue* value = find(args, name);
  // WHY beide: der Kanal schickt kleine Zahlen als 32 Bit, große als 64 Bit.
  if (value != nullptr && std::holds_alternative<int32_t>(*value)) {
    return std::get<int32_t>(*value);
  }
  if (value != nullptr && std::holds_alternative<int64_t>(*value)) {
    return std::get<int64_t>(*value);
  }
  fail(error, std::string("Feld ") + name + ": Zahl erwartet");
  return 0;
}

std::optional<std::string> optional_string(const EncodableMap* args, const char* name,
                                           std::string& error) {
  const EncodableValue* value = find(args, name);
  if (value == nullptr || std::holds_alternative<std::monostate>(*value)) {
    return std::nullopt;
  }
  const std::string* text = std::get_if<std::string>(value);
  if (text == nullptr) {
    fail(error, std::string("Feld ") + name + ": Text erwartet");
    return std::nullopt;
  }
  return *text;
}
