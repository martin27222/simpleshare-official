// WHAT: Texte: Einstellungen: Empfang und vertraute WLANs – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _SettingsWifi {
  // --- Einstellungen ---
  String get setDirectReceive;
  String get setDirectReceiveHint;
  String get setBackgroundWifi;
  String get setBackgroundWifiHint;
  String get setBackgroundWifiNever;
  String get setBackgroundWifiAlways;
  String get setBackgroundWifiTrusted;
  String get trustedWifis;
  String get trustedWifisHint;
  String trustCurrentWifi(String ssid);
  String wifiIsTrusted(String ssid);
  String wifiNoPassword(String ssid);
  String wifiSecurityUnknown(String ssid);
  String get wifiNone;
  String get wifiNeedsPermission;
  String get wifiLocationOff;
  String get wifiUnreadable;
  String get wifiAllow;
  String get wifiLocationOn;
  String get wifiPermissionNote;
  String get wifiPermissionDenied;
  String get wifiAddByName;
  String get wifiNameLabel;
  String get wifiNameInvalid;
  String get wifiAnyPassword;
  String get wifiPassword;
  String get wifiLogin;
  String get wifiOwnHotspot;
  String get wifiOwnHotspotHint;
  String get wifiAdd;
  String get wifiRemove;
  String wifiRemoved(String ssid);
  String get undo;
}

mixin _SettingsWifiDe on Strings {
  @override
  String get setDirectReceive => 'Direkt empfangen (WLAN, Tailscale)';
  @override
  String get setDirectReceiveHint => 'Aus = alles läuft über WebDAV.';
  @override
  String get setBackgroundWifi => 'Im Hintergrund über WLAN empfangen';
  @override
  String get setBackgroundWifiHint =>
      'Nie = über WLAN nur bei geöffneter App.  Immer = jedes Gerät im selben WLAN erreicht den Port.';
  @override
  String get setBackgroundWifiNever => 'Nie';
  @override
  String get setBackgroundWifiAlways => 'Immer';
  @override
  String get setBackgroundWifiTrusted => 'In vertrauten WLANs';
  @override
  String get trustedWifis => 'Vertraute WLANs';
  @override
  String get trustedWifisHint =>
      'Ist die App geschlossen, empfängt sie über WLAN nur in diesen Netzen.  '
      'Gilt nur für WLANs mit Passwort; die Liste bleibt auf diesem Gerät.  '
      'Ein anderes WLAN mit gleichem Namen und Passwort zählt ebenfalls.';
  @override
  String trustCurrentWifi(String ssid) => 'Aktuelles WLAN „$ssid“ vertrauen';
  @override
  String wifiIsTrusted(String ssid) => '„$ssid“ ist vertraut.';
  @override
  String wifiNoPassword(String ssid) => '„$ssid“ hat kein Passwort und lässt sich nicht vertrauen.';
  @override
  String wifiSecurityUnknown(String ssid) =>
      'Sicherung von „$ssid“ ist unbekannt; es lässt sich nicht vertrauen.';
  @override
  String get wifiNone => 'Nicht mit einem WLAN verbunden.';
  @override
  String get wifiNeedsPermission => 'Name des WLANs nicht lesbar: Standort-Recht fehlt.';
  @override
  String get wifiLocationOff => 'Name des WLANs nicht lesbar: Standort ist aus.';
  @override
  String get wifiUnreadable => 'Name des WLANs nicht lesbar.';
  @override
  String get wifiAllow => 'Erlauben';
  @override
  String get wifiLocationOn => 'Standort einschalten';
  @override
  String get wifiPermissionNote =>
      'Das System nennt den Namen des WLANs nur mit Standort-Recht.  '
      'Die App liest nur den Namen, nie den Ort.';
  @override
  String get wifiPermissionDenied =>
      'Standort-Recht abgelehnt.  Ändern in den Systemeinstellungen (Datenschutz bzw. Apps → SimpleShare).';
  @override
  String get wifiAddByName => 'Namen eingeben';
  @override
  String get wifiNameLabel => 'Name des WLANs';
  @override
  String get wifiNameInvalid => '1 bis 32 Zeichen (Umlaute zählen doppelt)';
  @override
  String get wifiAnyPassword => 'Jede Sicherung mit Passwort';
  @override
  String get wifiPassword => 'Passwort';
  @override
  String get wifiLogin => 'Anmeldung je Nutzer';
  @override
  String get wifiOwnHotspot => 'Eigener Hotspot';
  @override
  String get wifiOwnHotspotHint => 'Nur, wenn der Hotspot ein Passwort hat.';
  @override
  String get wifiAdd => 'Hinzufügen';
  @override
  String get wifiRemove => 'Entfernen';
  @override
  String wifiRemoved(String ssid) => '„$ssid“ entfernt';
  @override
  String get undo => 'Rückgängig';
}

mixin _SettingsWifiEn on Strings {
  @override
  String get setDirectReceive => 'Receive directly (Wi-Fi, Tailscale)';
  @override
  String get setDirectReceiveHint => 'Off = everything goes via WebDAV.';
  @override
  String get setBackgroundWifi => 'Receive in background via Wi-Fi';
  @override
  String get setBackgroundWifiHint =>
      'Never = via Wi-Fi only while the app is open.  Always = every device on the same Wi-Fi '
      'can reach the port.';
  @override
  String get setBackgroundWifiNever => 'Never';
  @override
  String get setBackgroundWifiAlways => 'Always';
  @override
  String get setBackgroundWifiTrusted => 'On trusted Wi-Fi';
  @override
  String get trustedWifis => 'Trusted Wi-Fi networks';
  @override
  String get trustedWifisHint =>
      'While the app is closed, it receives via Wi-Fi only on these networks.  '
      'Only Wi-Fi with a password counts; the list stays on this device.  '
      'Another Wi-Fi with the same name and password counts too.';
  @override
  String trustCurrentWifi(String ssid) => 'Trust current Wi-Fi “$ssid”';
  @override
  String wifiIsTrusted(String ssid) => '“$ssid” is trusted.';
  @override
  String wifiNoPassword(String ssid) => '“$ssid” has no password and cannot be trusted.';
  @override
  String wifiSecurityUnknown(String ssid) =>
      'Security of “$ssid” is unknown; it cannot be trusted.';
  @override
  String get wifiNone => 'Not connected to Wi-Fi.';
  @override
  String get wifiNeedsPermission => 'Wi-Fi name not readable: location permission missing.';
  @override
  String get wifiLocationOff => 'Wi-Fi name not readable: location is off.';
  @override
  String get wifiUnreadable => 'Wi-Fi name not readable.';
  @override
  String get wifiAllow => 'Allow';
  @override
  String get wifiLocationOn => 'Turn on location';
  @override
  String get wifiPermissionNote =>
      'The system reveals the Wi-Fi name only with location permission.  '
      'The app reads only the name, never the location.';
  @override
  String get wifiPermissionDenied =>
      'Location permission denied.  Change it in system settings (Privacy or Apps → SimpleShare).';
  @override
  String get wifiAddByName => 'Enter name';
  @override
  String get wifiNameLabel => 'Wi-Fi name';
  @override
  String get wifiNameInvalid => '1 to 32 characters (accented letters count double)';
  @override
  String get wifiAnyPassword => 'Any security with a password';
  @override
  String get wifiPassword => 'Password';
  @override
  String get wifiLogin => 'Login per user';
  @override
  String get wifiOwnHotspot => 'Own hotspot';
  @override
  String get wifiOwnHotspotHint => 'Only if the hotspot has a password.';
  @override
  String get wifiAdd => 'Add';
  @override
  String get wifiRemove => 'Remove';
  @override
  String wifiRemoved(String ssid) => '“$ssid” removed';
  @override
  String get undo => 'Undo';
}
