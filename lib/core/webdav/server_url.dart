// WHAT: Welche Server-Adressen überhaupt angesprochen werden.
// WHY: eigene Datei: dieselbe Regel gilt für den WebDAV-Client und für Adressen, die vom Server kommen (Umzugs-Hinweis, PLAN D41).

/// Nur https; http allein für Loopback (Tests).  WHY: Basic-Auth sendet das Passwort sonst im
/// Klartext.
bool isAllowedServerUrl(Uri url) =>
    url.host.isNotEmpty &&
    (url.isScheme('https') || (url.isScheme('http') && _isLoopback(url.host)));

bool _isLoopback(String host) => host == 'localhost' || host == '127.0.0.1' || host == '::1';
