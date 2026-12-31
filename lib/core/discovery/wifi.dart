// WHAT: Das WLAN hinter einer eigenen Adresse, wie das System es meldet: Name + Art der Sicherung (PLAN D27).
// WHY: eigene Typen statt Text: was „vertraut" heißt, entscheidet `app/wifi_trust.dart` über eine erschöpfende Fallunterscheidung; ein unbekannter Wert ist dort automatisch nie vertraut.

/// Art der Sicherung eines WLANs.  [personal] = Passwort (WPA2/WPA3-Personal, SAE),
/// [enterprise] = Anmeldung je Nutzer (802.1X/EAP).  [owe] = verschlüsselt, aber ohne Passwort
/// („Enhanced Open").
enum WifiSecurity { open, owe, wep, personal, enterprise, unknown }

/// Warum der Name des WLANs nicht lesbar ist.  [permission] = Standort-Recht fehlt,
/// [locationOff] = Standort im System aus, [unknown] = System nennt keinen Grund.
enum WifiUnreadable { permission, locationOff, unknown }

/// Was die Plattform zu einer WLAN-Schnittstelle meldet.
sealed class WifiName {
  const WifiName();
}

final class KnownWifi extends WifiName {
  const KnownWifi(this.ssid, this.security);

  /// Name des WLANs (SSID), genau wie gemeldet.
  final String ssid;
  final WifiSecurity security;

  @override
  bool operator ==(Object other) =>
      other is KnownWifi && other.ssid == ssid && other.security == security;

  @override
  int get hashCode => Object.hash(ssid, security);
}

final class UnreadableWifi extends WifiName {
  const UnreadableWifi(this.reason);

  final WifiUnreadable reason;

  @override
  bool operator ==(Object other) => other is UnreadableWifi && other.reason == reason;

  @override
  int get hashCode => reason.hashCode;
}
