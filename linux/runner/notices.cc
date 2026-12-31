// WHAT: Umsetzung von `notices.h`: Benachrichtigungen über GNotification.
// WHY: Zweck und Grenzen stehen einmal in `notices.h`; hier nur die Aufrufe von GLib/GTK.

#include "runner/notices.h"

void Notices::show(const std::string& key, const std::string& title, const std::string& text,
                   const std::string& action, const std::optional<std::string>& item_id) const {
  g_autoptr(GNotification) notice = g_notification_new(title.c_str());
  g_notification_set_body(notice, text.c_str());
  // Leerer Text = kein Element (der Typ `(ss)` kennt kein „fehlt").
  g_notification_set_default_action_and_target_value(
      notice, "app.notice",
      g_variant_new("(ss)", action.c_str(), item_id.value_or(std::string()).c_str()));
  g_application_send_notification(app_, key.c_str(), notice);
}

void Notices::cancel(const std::string& key) const {
  g_application_withdraw_notification(app_, key.c_str());
}
