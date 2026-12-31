// WHAT: Vertraute WLANs (PLAN D27): Einstellung mit 3 Stufen, Liste, Entscheidung je Schnittstelle, Übernahme alter Dateien.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/plan.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/wifi_trust.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/protocol/models.dart';

const PeerPolicy live = PeerPolicy(allowLoopback: false);
const KnownWifi home = KnownWifi('Zuhause', WifiSecurity.personal);
final AppSettings android = AppSettings.defaults(DevicePlatform.android);
final AppSettings trusting = android.copyWith(
  backgroundWifi: WifiBackground.trusted,
  trustedWifis: withTrusted(const <TrustedWifi>[], home),
  backgroundTailnet: false,
);

NetworkFacts wifiNet(WifiName? wifi, {String ip = '192.168.1.20'}) => NetworkFacts(
  interfaces: <LocalInterface>[LocalInterface(ip: ip, transport: Transport.wifi, wifi: wifi)],
  metered: false,
);

List<String> boundClosed(
  AppSettings settings,
  NetworkFacts network, {
  DevicePlatform platform = DevicePlatform.android,
}) => runPlan(
  settings: settings,
  network: network,
  policy: live,
  platform: platform,
  appOpen: false,
  closedAt: null,
  now: DateTime.utc(2026, 12, 23),
).bindAddresses.map((InternetAddress a) => a.address).toList();

void main() {
  group('Vertrauen', () {
    test('nur WLANs mit Passwort oder Anmeldung lassen sich vertrauen', () {
      for (final WifiSecurity s in WifiSecurity.values) {
        final bool expected = s == WifiSecurity.personal || s == WifiSecurity.enterprise;
        expect(canTrust(s), expected, reason: s.name);
        final KnownWifi wifi = KnownWifi('Netz', s);
        if (expected) {
          expect(isTrusted(wifi, withTrusted(const <TrustedWifi>[], wifi)), isTrue);
        } else {
          expect(() => withTrusted(const <TrustedWifi>[], wifi), throwsArgumentError);
        }
      }
    });

    test('Evil Twin: gleicher Name, aber offen/OWE/andere Sicherung → nicht vertraut', () {
      final List<TrustedWifi> list = withTrusted(const <TrustedWifi>[], home);
      expect(isTrusted(home, list), isTrue);
      expect(isTrusted(const KnownWifi('Zuhause', WifiSecurity.open), list), isFalse);
      expect(isTrusted(const KnownWifi('Zuhause', WifiSecurity.owe), list), isFalse);
      expect(isTrusted(const KnownWifi('Zuhause', WifiSecurity.unknown), list), isFalse);
      expect(isTrusted(const KnownWifi('Zuhause', WifiSecurity.enterprise), list), isFalse);
      expect(isTrusted(const KnownWifi('zuhause', WifiSecurity.personal), list), isFalse);
    });

    test('von Hand eingetragen: jede Sicherung mit Passwort, nie offen', () {
      final List<TrustedWifi> list = withTrustedName(const <TrustedWifi>[], '  Büro  ');
      expect(list.single, const TrustedWifi(ssid: 'Büro', security: null));
      expect(isTrusted(const KnownWifi('Büro', WifiSecurity.personal), list), isTrue);
      expect(isTrusted(const KnownWifi('Büro', WifiSecurity.enterprise), list), isTrue);
      expect(isTrusted(const KnownWifi('Büro', WifiSecurity.open), list), isFalse);
      expect(isTrusted(const KnownWifi('Büro', WifiSecurity.wep), list), isFalse);
    });

    test('Name: 1–32 Bytes UTF-8; doppelt = unverändert; Obergrenze; entfernen', () {
      expect(() => withTrustedName(const <TrustedWifi>[], '   '), throwsFormatException);
      expect(withTrustedName(const <TrustedWifi>[], 'a' * 32), hasLength(1));
      expect(() => withTrustedName(const <TrustedWifi>[], 'a' * 33), throwsFormatException);
      // 16 × „ä“ = 32 Bytes, 17 × = 34 Bytes
      expect(withTrustedName(const <TrustedWifi>[], 'ä' * 16), hasLength(1));
      expect(() => withTrustedName(const <TrustedWifi>[], 'ä' * 17), throwsFormatException);
      final List<TrustedWifi> one = withTrusted(const <TrustedWifi>[], home);
      expect(withTrusted(one, home), same(one));
      final List<TrustedWifi> full = List<TrustedWifi>.generate(
        config.trustedWifiMax,
        (int i) => TrustedWifi(ssid: 'n$i', security: null),
      );
      expect(() => withTrustedName(full, 'neu'), throwsFormatException);
      expect(withoutTrusted(one, one.single), isEmpty);
    });

    test('aktuelles WLAN: erste WLAN-Schnittstelle; ohne Meldung = nicht lesbar', () {
      expect(currentWifi(NetworkFacts.none), isNull);
      expect(currentWifi(wifiNet(home)), home);
      expect(currentWifi(wifiNet(null)), const UnreadableWifi(WifiUnreadable.unknown));
    });
  });

  group('Port bei geschlossener App (D27)', () {
    test('„Nie": WLAN zu; „Immer": WLAN und Kabel offen', () {
      final AppSettings never = trusting.copyWith(backgroundWifi: WifiBackground.never);
      final AppSettings always = trusting.copyWith(backgroundWifi: WifiBackground.always);
      expect(boundClosed(never, wifiNet(home)), isEmpty);
      expect(boundClosed(always, wifiNet(const KnownWifi('Café', WifiSecurity.open))), <String>[
        '192.168.1.20',
      ]);
      expect(
        boundClosed(
          always,
          const NetworkFacts(
            interfaces: <LocalInterface>[
              LocalInterface(ip: '192.168.2.5', transport: Transport.ethernet),
            ],
            metered: false,
          ),
        ),
        <String>['192.168.2.5'],
      );
    });

    test('„In vertrauten WLANs": nur das vertraute WLAN mit lesbarem Namen', () {
      expect(boundClosed(trusting, wifiNet(home)), <String>['192.168.1.20']);
      expect(
        boundClosed(trusting, wifiNet(const KnownWifi('Café', WifiSecurity.personal))),
        isEmpty,
      );
      expect(
        boundClosed(trusting, wifiNet(const KnownWifi('Zuhause', WifiSecurity.open))),
        isEmpty,
      );
      for (final WifiUnreadable r in WifiUnreadable.values) {
        expect(boundClosed(trusting, wifiNet(UnreadableWifi(r))), isEmpty, reason: r.name);
      }
      expect(boundClosed(trusting, wifiNet(null)), isEmpty);
    });

    test('„In vertrauten WLANs": Kabel zu, eigener Hotspot nur wenn eingeschaltet', () {
      const NetworkFacts mixed = NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '192.168.2.5', transport: Transport.ethernet),
          LocalInterface(ip: '192.168.43.1', transport: Transport.hotspot),
          LocalInterface(ip: '192.168.1.20', transport: Transport.wifi, wifi: home),
        ],
        metered: false,
      );
      expect(boundClosed(trusting, mixed), <String>['192.168.1.20']);
      expect(boundClosed(trusting.copyWith(trustOwnHotspot: true), mixed), <String>[
        '192.168.1.20',
        '192.168.43.1',
      ]);
    });

    test('Nachlauf gilt auch bei „vertraut"; danach im fremden WLAN zu', () {
      final DateTime now = DateTime.utc(2026, 12, 23);
      List<String> at(DateTime closedAt) => runPlan(
        settings: trusting,
        network: wifiNet(const KnownWifi('Café', WifiSecurity.personal)),
        policy: live,
        platform: DevicePlatform.android,
        appOpen: false,
        closedAt: closedAt,
        now: now,
      ).bindAddresses.map((InternetAddress a) => a.address).toList();
      expect(at(now.subtract(const Duration(seconds: 10))), <String>['192.168.1.20']);
      expect(at(now.subtract(const Duration(seconds: 30))), isEmpty);
    });

    test('Rückweg nach älterer Version: alter Schalter aus + Liste bleibt, Stufe Nie', () {
      final Map<String, Object?> json = trusting.toJson()..remove('wifiBackground');
      final AppSettings loaded = AppSettings.fromJson(json, DevicePlatform.android);
      expect(loaded.backgroundWifi, WifiBackground.never);
      expect(loaded.trustedWifis, trusting.trustedWifis);
    });

    test('gleiche Adresse an zwei Schnittstellen: nur offen, wenn beide dürfen', () {
      const NetworkFacts twice = NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '192.168.1.20', transport: Transport.wifi, wifi: home),
          LocalInterface(ip: '192.168.1.20', transport: Transport.ethernet),
        ],
        metered: false,
      );
      expect(boundClosed(trusting, twice), isEmpty);
      expect(boundClosed(trusting.copyWith(backgroundWifi: WifiBackground.always), twice), <String>[
        '192.168.1.20',
      ]);
    });

    test('App offen: jedes erlaubte WLAN offen, unabhängig von der Liste', () {
      final RunPlan open = runPlan(
        settings: trusting,
        network: wifiNet(const KnownWifi('Café', WifiSecurity.open)),
        policy: live,
        platform: DevicePlatform.android,
        appOpen: true,
        closedAt: null,
        now: DateTime.utc(2026, 12, 23),
      );
      expect(open.bindAddresses, hasLength(1));
    });

    test('Android: Dienst liest den WLAN-Namen nur bei „In vertrauten WLANs"', () {
      RunPlan p(AppSettings s, DevicePlatform platform) => runPlan(
        settings: s,
        network: wifiNet(home),
        policy: live,
        platform: platform,
        appOpen: false,
        closedAt: null,
        now: DateTime.utc(2026, 12, 23),
      );
      expect(p(trusting, DevicePlatform.android).background.receiveService, isTrue);
      expect(p(trusting, DevicePlatform.android).background.readsWifiName, isTrue);
      expect(
        p(
          trusting.copyWith(backgroundWifi: WifiBackground.always),
          DevicePlatform.android,
        ).background.readsWifiName,
        isFalse,
      );
      expect(
        p(trusting.copyWith(directReceive: false), DevicePlatform.android).background.readsWifiName,
        isFalse,
      );
      expect(p(trusting, DevicePlatform.macos).background.readsWifiName, isFalse);
      expect(boundClosed(trusting, wifiNet(home), platform: DevicePlatform.linux), <String>[
        '192.168.1.20',
      ]);
    });
  });

  group('Datei', () {
    test('speichern und laden', () {
      final AppSettings changed = trusting.copyWith(
        trustedWifis: withTrustedName(trusting.trustedWifis, 'Büro'),
        trustOwnHotspot: true,
      );
      final AppSettings loaded = AppSettings.fromJson(changed.toJson(), DevicePlatform.android);
      expect(loaded.backgroundWifi, WifiBackground.trusted);
      expect(loaded.trustedWifis, changed.trustedWifis);
      expect(loaded.trustOwnHotspot, isTrue);
      // Ältere App-Version liest den alten Schalter: „vertraut" wird dort aus.
      expect(changed.toJson()['backgroundWifi'], isFalse);
      expect(
        trusting.copyWith(backgroundWifi: WifiBackground.always).toJson()['backgroundWifi'],
        isTrue,
      );
    });

    test('alte Datei: Schalter aus → Nie, an → Immer; ohne Liste → leer', () {
      Map<String, Object?> old(bool on) => android.toJson()
        ..remove('wifiBackground')
        ..remove('trustedWifis')
        ..remove('trustOwnHotspot')
        ..['backgroundWifi'] = on;
      final AppSettings off = AppSettings.fromJson(old(false), DevicePlatform.android);
      final AppSettings on = AppSettings.fromJson(old(true), DevicePlatform.android);
      expect(off.backgroundWifi, WifiBackground.never);
      expect(on.backgroundWifi, WifiBackground.always);
      expect(on.trustedWifis, isEmpty);
      expect(on.trustOwnHotspot, isFalse);
    });

    test('kaputte Liste fällt auf: offenes WLAN, doppelt, zu viele, falscher Typ', () {
      Map<String, Object?> withList(List<Object?> list) =>
          android.toJson()..['trustedWifis'] = list;
      void bad(List<Object?> list) => expect(
        () => AppSettings.fromJson(withList(list), DevicePlatform.android),
        throwsFormatException,
      );
      bad(<Object?>[
        <String, Object?>{'ssid': 'X', 'security': 'open'},
      ]);
      bad(<Object?>[
        <String, Object?>{'ssid': 'X', 'security': 'owe'},
      ]);
      bad(<Object?>[
        <String, Object?>{'ssid': '', 'security': null},
      ]);
      bad(<Object?>[
        <String, Object?>{'ssid': 'X', 'security': null},
        <String, Object?>{'ssid': 'X', 'security': null},
      ]);
      bad(<Object?>['X']);
      bad(
        List<Object?>.generate(
          config.trustedWifiMax + 1,
          (int i) => <String, Object?>{'ssid': 'n$i', 'security': null},
        ),
      );
      expect(
        () => AppSettings.fromJson(
          android.toJson()..['wifiBackground'] = 'sometimes',
          DevicePlatform.android,
        ),
        throwsFormatException,
      );
    });
  });
}
