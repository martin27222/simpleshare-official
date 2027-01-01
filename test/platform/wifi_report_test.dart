// WHAT: Netz-Eintrag der Plattformen → WLAN (PLAN D27): Zuordnung der Rohwerte, strenges Lesen.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/platform/wifi_report.dart';

void main() {
  test('Android: Konstanten von WifiInfo.SECURITY_TYPE_*', () {
    expect(androidSecurity(0), WifiSecurity.open);
    expect(androidSecurity(1), WifiSecurity.wep);
    expect(androidSecurity(2), WifiSecurity.personal);
    expect(androidSecurity(3), WifiSecurity.enterprise);
    expect(androidSecurity(4), WifiSecurity.personal);
    expect(androidSecurity(6), WifiSecurity.owe);
    expect(androidSecurity(9), WifiSecurity.enterprise);
    expect(androidSecurity(10), WifiSecurity.unknown);
    expect(androidSecurity(-1), WifiSecurity.unknown);
    expect(androidSecurity(99), WifiSecurity.unknown);
  });

  test('macOS: CWSecurity', () {
    expect(macSecurity(0), WifiSecurity.open);
    expect(macSecurity(1), WifiSecurity.wep);
    expect(macSecurity(6), WifiSecurity.wep);
    expect(macSecurity(4), WifiSecurity.personal);
    expect(macSecurity(11), WifiSecurity.personal);
    expect(macSecurity(9), WifiSecurity.enterprise);
    expect(macSecurity(14), WifiSecurity.owe);
    expect(macSecurity(15), WifiSecurity.owe);
    expect(macSecurity(9223372036854775807), WifiSecurity.unknown);
  });

  test('Linux: NetworkManager-Merkmale', () {
    expect(linuxSecurity(flags: 0, wpa: 0, rsn: 0), WifiSecurity.open);
    expect(linuxSecurity(flags: 1, wpa: 0, rsn: 0), WifiSecurity.wep);
    expect(linuxSecurity(flags: 1, wpa: 0, rsn: 0x188), WifiSecurity.personal);
    expect(linuxSecurity(flags: 1, wpa: 0, rsn: 0x488), WifiSecurity.personal);
    expect(linuxSecurity(flags: 1, wpa: 0x288, rsn: 0x288), WifiSecurity.enterprise);
    expect(linuxSecurity(flags: 1, wpa: 0, rsn: 0x888), WifiSecurity.owe);
    // OWE-Übergang: offenes Netz mit OWE-Merkmal
    expect(linuxSecurity(flags: 0, wpa: 0, rsn: 0x1000), WifiSecurity.owe);
    expect(linuxSecurity(flags: 1, wpa: 0, rsn: 0x8), WifiSecurity.unknown);
  });

  test('Windows: DOT11_AUTH_ALGORITHM + Verschlüsselung', () {
    expect(windowsSecurity(auth: 1, encrypted: false), WifiSecurity.open);
    expect(windowsSecurity(auth: 1, encrypted: true), WifiSecurity.wep);
    expect(windowsSecurity(auth: 2, encrypted: true), WifiSecurity.wep);
    expect(windowsSecurity(auth: 7, encrypted: true), WifiSecurity.personal);
    expect(windowsSecurity(auth: 9, encrypted: true), WifiSecurity.personal);
    expect(windowsSecurity(auth: 6, encrypted: true), WifiSecurity.enterprise);
    expect(windowsSecurity(auth: 11, encrypted: true), WifiSecurity.enterprise);
    expect(windowsSecurity(auth: 10, encrypted: true), WifiSecurity.owe);
    expect(windowsSecurity(auth: 5, encrypted: false), WifiSecurity.unknown);
    expect(windowsSecurity(auth: 0x80000001, encrypted: true), WifiSecurity.unknown);
    expect(
      readWifi(<String, Object?>{
        'ssid': 'Zuhause',
        'wifiAuth': 7,
        'wifiEncrypted': true,
      }, DevicePlatform.windows),
      const KnownWifi('Zuhause', WifiSecurity.personal),
    );
  });

  test('Eintrag: Grund, Name + Sicherung, leerer Name, fehlende Felder fallen auf', () {
    expect(
      readWifi(<String, Object?>{'wifiUnreadable': 'permission'}, DevicePlatform.android),
      const UnreadableWifi(WifiUnreadable.permission),
    );
    expect(
      readWifi(<String, Object?>{'ssid': 'Zuhause', 'wifiSecurity': 4}, DevicePlatform.macos),
      const KnownWifi('Zuhause', WifiSecurity.personal),
    );
    expect(
      readWifi(<String, Object?>{
        'ssid': 'Zuhause',
        'wifiFlags': 1,
        'wifiWpaFlags': 0,
        'wifiRsnFlags': 0x188,
      }, DevicePlatform.linux),
      const KnownWifi('Zuhause', WifiSecurity.personal),
    );
    expect(
      readWifi(<String, Object?>{'ssid': '', 'wifiSecurity': 2}, DevicePlatform.android),
      const UnreadableWifi(WifiUnreadable.unknown),
    );
    expect(() => readWifi(<String, Object?>{}, DevicePlatform.android), throwsFormatException);
    expect(
      () => readWifi(<String, Object?>{'ssid': 'X'}, DevicePlatform.android),
      throwsFormatException,
    );
    expect(
      () => readWifi(<String, Object?>{'wifiUnreadable': 'nope'}, DevicePlatform.android),
      throwsFormatException,
    );
  });
}
