// WHAT: Umsetzung von `args.h`: Argumente eines Auftrags aus Dart streng lesen.
// WHY: Zweck und Grenzen stehen einmal in `args.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/args.h"

namespace {

/// Wert unter [name], oder `nullptr` (dann ist [error] gesetzt, außer [optional]).
FlValue* lookup(FlValue* args, const char* name, FlValueType type, bool optional,
                std::string& error) {
  FlValue* value = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                       ? fl_value_lookup_string(args, name)
                       : nullptr;
  const bool absent = value == nullptr || fl_value_get_type(value) == FL_VALUE_TYPE_NULL;
  if (absent && optional) {
    return nullptr;
  }
  if (absent || fl_value_get_type(value) != type) {
    fail(error, std::string("Argument \"") + name + "\" fehlt oder hat den falschen Typ");
    return nullptr;
  }
  return value;
}

}  // namespace

void fail(std::string& error, const std::string& message) {
  if (error.empty()) {
    error = message;
  }
}

std::string need_string(FlValue* args, const char* name, std::string& error) {
  FlValue* value = lookup(args, name, FL_VALUE_TYPE_STRING, false, error);
  return value == nullptr ? std::string() : std::string(fl_value_get_string(value));
}

int64_t need_int(FlValue* args, const char* name, std::string& error) {
  FlValue* value = lookup(args, name, FL_VALUE_TYPE_INT, false, error);
  return value == nullptr ? 0 : fl_value_get_int(value);
}

FlValue* need_map(FlValue* args, const char* name, std::string& error) {
  return lookup(args, name, FL_VALUE_TYPE_MAP, false, error);
}

std::optional<std::string> optional_string(FlValue* args, const char* name, std::string& error) {
  FlValue* value = lookup(args, name, FL_VALUE_TYPE_STRING, true, error);
  return value == nullptr ? std::nullopt : std::optional<std::string>(fl_value_get_string(value));
}
