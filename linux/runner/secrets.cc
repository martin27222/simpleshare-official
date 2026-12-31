// WHAT: Umsetzung von `secrets.h`: Geheimnisse im Schlüsselbund (Secret Service).
// WHY: Zweck und Grenzen stehen einmal in `secrets.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/secrets.h"

#include <libsecret/secret.h>

#include "runner/args.h"

namespace {

const SecretSchema* schema() {
  static const SecretSchema value = {
      APPLICATION_ID,
      SECRET_SCHEMA_NONE,
      {{"key", SECRET_SCHEMA_ATTRIBUTE_STRING}, {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING}},
  };
  return &value;
}

/// `true` = gut gegangen.
bool check(GError* failure, std::string& error) {
  if (failure == nullptr) {
    return true;
  }
  fail(error, std::string("Schlüsselbund: ") + failure->message);
  g_error_free(failure);
  return false;
}

/// Ein Treffer für [key] liegt in einem gesperrten Schlüsselbund.  WHY: bricht der Nutzer das
/// Entsperren ab, meldet `secret_password_lookup_sync` nur „nichts da“ – die App böte dann
/// „Einrichten“ an und überschriebe die Identität.
bool locked_match(const std::string& key, std::string& error) {
  GError* failure = nullptr;
  g_autoptr(SecretService) service = secret_service_get_sync(SECRET_SERVICE_NONE, nullptr, &failure);
  if (!check(failure, error)) {
    return false;
  }
  g_autoptr(GHashTable) attributes = secret_attributes_build(schema(), "key", key.c_str(), nullptr);
  GList* items = secret_service_search_sync(service, schema(), attributes, SECRET_SEARCH_ALL,
                                            nullptr, &failure);
  if (!check(failure, error)) {
    return false;
  }
  bool locked = false;
  for (GList* item = items; item != nullptr; item = item->next) {
    locked = locked || secret_item_get_locked(SECRET_ITEM(item->data));
  }
  g_list_free_full(items, g_object_unref);
  return locked;
}

}  // namespace

std::optional<std::string> Secrets::read(const std::string& key, std::string& error) const {
  GError* failure = nullptr;
  gchar* value =
      secret_password_lookup_sync(schema(), nullptr, &failure, "key", key.c_str(), nullptr);
  if (!check(failure, error)) {
    return std::nullopt;
  }
  if (value == nullptr) {
    if (locked_match(key, error)) {
      fail(error, "Schlüsselbund gesperrt");
    }
    return std::nullopt;
  }
  std::string result(value);
  secret_password_free(value);
  return result;
}

void Secrets::write(const std::string& key, const std::string& value, std::string& error) const {
  GError* failure = nullptr;
  const std::string label = "SimpleShare: " + key;
  secret_password_store_sync(schema(), SECRET_COLLECTION_DEFAULT, label.c_str(), value.c_str(),
                             nullptr, &failure, "key", key.c_str(), nullptr);
  check(failure, error);
}

void Secrets::remove(const std::string& key, std::string& error) const {
  GError* failure = nullptr;
  secret_password_clear_sync(schema(), nullptr, &failure, "key", key.c_str(), nullptr);
  check(failure, error);
}
