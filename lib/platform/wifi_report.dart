// WHAT: Liest das WLAN aus dem Netz-Eintrag einer Plattform (PLAN D27): Name + Rohwert der Sicherung.
// WHY: Rohwerte hier abbilden statt nativ: nativer Code entscheidet nichts; die Zuordnung ist so je Plattform in Dart testbar (`test/platform/wifi_report_test.dart`).

import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';

/// Eintrag einer WLAN-Schnittstelle: entweder `wifiUnreadable` (Grund) oder `ssid` + Sicherung
/// (Android/macOS: `wifiSecurity`; Linux: `wifiFlags`, `wifiWpaFlags`, `wifiRsnFlags`;
/// Windows: `wifiAuth`, `wifiEncrypted`).
WifiName readWifi(Map<String, Object?> entry, DevicePlatform platform) {
  if (entry.containsKey('wifiUnreadable')) {
    return UnreadableWifi(readEnum(entry, 'wifiUnreadable', WifiUnreadable.values));
  }
  final String ssid = readField<String>(entry, 'ssid');
  final WifiSecurity security = switch (platform) {
    DevicePlatform.android => androidSecurity(readField<int>(entry, 'wifiSecurity')),
    DevicePlatform.macos => macSecurity(readField<int>(entry, 'wifiSecurity')),
    DevicePlatform.linux => linuxSecurity(
      flags: readField<int>(entry, 'wifiFlags'),
      wpa: readField<int>(entry, 'wifiWpaFlags'),
      rsn: readField<int>(entry, 'wifiRsnFlags'),
    ),
    DevicePlatform.windows => windowsSecurity(
      auth: readField<int>(entry, 'wifiAuth'),
      encrypted: readField<bool>(entry, 'wifiEncrypted'),
    ),
  };
  // WHY leerer Name = nicht lesbar: so melden Systeme ein verborgenes oder geschwärztes WLAN.
  return ssid.isEmpty ? const UnreadableWifi(WifiUnreadable.unknown) : KnownWifi(ssid, security);
}

/// `WifiInfo.getCurrentSecurityType()` (Android 12+, Konstanten `WifiInfo.SECURITY_TYPE_*`).
WifiSecurity androidSecurity(int type) => switch (type) {
  0 => WifiSecurity.open,
  1 => WifiSecurity.wep,
  // PSK, SAE (WPA3), WAPI-PSK, DPP (Schlüssel per QR)
  2 || 4 || 7 || 13 => WifiSecurity.personal,
  // EAP, EAP-Suite-B-192, WAPI-Zertifikat, EAP-WPA3-Enterprise, Passpoint R1/R2, R3
  3 || 5 || 8 || 9 || 11 || 12 => WifiSecurity.enterprise,
  6 => WifiSecurity.owe,
  // OSEN (Anmeldung zu Passpoint ohne Schlüssel), UNKNOWN (-1), Künftiges
  _ => WifiSecurity.unknown,
};

/// `CWSecurity` (CoreWLAN, macOS) als Zahl.
WifiSecurity macSecurity(int raw) => switch (raw) {
  0 => WifiSecurity.open,
  // WEP, Dynamic WEP
  1 || 6 => WifiSecurity.wep,
  // WPA/WPA2/WPA3-Personal, gemischt, WPA3-Übergang
  2 || 3 || 4 || 5 || 11 || 13 => WifiSecurity.personal,
  // WPA/WPA2/WPA3-Enterprise, gemischt
  7 || 8 || 9 || 10 || 12 => WifiSecurity.enterprise,
  // OWE, OWE-Übergang
  14 || 15 => WifiSecurity.owe,
  _ => WifiSecurity.unknown,
};

// NetworkManager `NM80211ApFlags` / `NM80211ApSecurityFlags`.
const int _nmPrivacy = 0x1;
const int _nmPsk = 0x100;
const int _nm8021x = 0x200;
const int _nmSae = 0x400;
const int _nmOwe = 0x800;
const int _nmOweTransition = 0x1000;
const int _nmSuiteB = 0x2000;

/// Zugangspunkt laut NetworkManager (`Flags`, `WpaFlags`, `RsnFlags`).
/// WHY OWE zuerst: ein Übergangs-Netz meldet sich offen mit OWE-Merkmal → nie vertraubar.
WifiSecurity linuxSecurity({required int flags, required int wpa, required int rsn}) {
  final int keys = wpa | rsn;
  if (keys & (_nmOwe | _nmOweTransition) != 0) {
    return WifiSecurity.owe;
  }
  if (keys & (_nm8021x | _nmSuiteB) != 0) {
    return WifiSecurity.enterprise;
  }
  if (keys & (_nmPsk | _nmSae) != 0) {
    return WifiSecurity.personal;
  }
  if (keys != 0) {
    return WifiSecurity.unknown;
  }
  return flags & _nmPrivacy != 0 ? WifiSecurity.wep : WifiSecurity.open;
}

/// Windows: `DOT11_AUTH_ALGORITHM` (wlantypes.h) + `bSecurityEnabled` der aktuellen Verbindung.
/// WHY [encrypted]: „offen" mit Verschlüsselung ist WEP mit offener Anmeldung.
WifiSecurity windowsSecurity({required int auth, required bool encrypted}) => switch (auth) {
  1 => encrypted ? WifiSecurity.wep : WifiSecurity.open,
  // SHARED_KEY
  2 => WifiSecurity.wep,
  // WPA_PSK, RSNA_PSK (WPA2-Personal), WPA3_SAE
  4 || 7 || 9 => WifiSecurity.personal,
  // WPA, RSNA (WPA2-Enterprise), WPA3_ENT_192, WPA3_ENT
  3 || 6 || 8 || 11 => WifiSecurity.enterprise,
  10 => WifiSecurity.owe,
  // WPA_NONE (Ad-hoc), Hersteller-eigene (ab 0x80000000), Künftiges
  _ => WifiSecurity.unknown,
};
