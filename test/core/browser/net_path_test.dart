// WHAT: Wege für „Mit Person in der Nähe teilen“: Schnittstellenwahl (D42 N2) und neuer App-Hotspot.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/browser/net_path.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';

const PeerPolicy policy = PeerPolicy(allowLoopback: false);

LocalInterface nic(String ip, Transport t, [int? prefix = 24]) =>
    LocalInterface(ip: ip, transport: t, prefixLength: prefix);

void main() {
  group('Weg 1: Schnittstellenwahl (D42 N2)', () {
    test('WLAN vor Ethernet, unabhängig von der Reihenfolge', () {
      final NetPath path = wifiPath(<LocalInterface>[
        nic('10.0.0.5', Transport.ethernet),
        nic('192.168.1.7', Transport.wifi),
      ], policy)!;
      expect(path.way, NetWay.wifi);
      expect(path.address.address, '192.168.1.7');
      expect(path.prefixLength, 24);
    });

    test('Nur Ethernet → Ethernet; mehrere WLAN → die erste', () {
      expect(
        wifiPath(<LocalInterface>[
          nic('10.0.0.5', Transport.ethernet, 16),
        ], policy)!.address.address,
        '10.0.0.5',
      );
      expect(
        wifiPath(<LocalInterface>[
          nic('192.168.2.1', Transport.wifi),
          nic('192.168.1.1', Transport.wifi),
        ], policy)!.address.address,
        '192.168.2.1',
      );
    });

    test(
      'Nie Mobilfunk, VPN/Tailscale, Hotspot, Unbekanntes, öffentliche Adresse, ohne Präfix',
      () {
        expect(
          wifiPath(<LocalInterface>[
            nic('10.1.2.3', Transport.cellular),
            nic('100.64.1.2', Transport.vpn),
            nic('192.168.43.1', Transport.hotspot),
            nic('192.168.5.5', Transport.other),
            nic('8.8.8.8', Transport.wifi),
            nic('192.168.1.9', Transport.wifi, null),
            nic('fe80::1', Transport.wifi),
          ], policy),
          isNull,
        );
      },
    );
  });

  group('Weg 2: neuer App-Hotspot', () {
    test('Nur die neue Hotspot-Adresse, nie der schon laufende System-Hotspot', () {
      final List<LocalInterface> before = <LocalInterface>[
        nic('192.168.43.1', Transport.hotspot),
        nic('192.168.1.7', Transport.wifi),
      ];
      final List<LocalInterface> after = <LocalInterface>[
        ...before,
        nic('192.168.49.1', Transport.hotspot),
      ];
      final NetPath path = appHotspotPath(before, after, policy)!;
      expect(path.way, NetWay.hotspot);
      expect(path.address.address, '192.168.49.1');
      expect(appHotspotPath(before, before, policy), isNull);
    });
  });

  group('Subnetzfilter (N8)', () {
    test('/24, /16, /30 und /32', () {
      NetPath p(String ip, int prefix) =>
          NetPath(way: NetWay.wifi, address: InternetAddress(ip), prefixLength: prefix);
      bool has(NetPath path, String ip) => path.contains(InternetAddress(ip));
      final NetPath c24 = p('192.168.1.7', 24);
      expect(has(c24, '192.168.1.200'), isTrue);
      expect(has(c24, '192.168.2.1'), isFalse);
      final NetPath c16 = p('10.5.1.1', 16);
      expect(has(c16, '10.5.200.3'), isTrue);
      expect(has(c16, '10.6.0.1'), isFalse);
      final NetPath c30 = p('10.0.0.5', 30);
      expect(has(c30, '10.0.0.6'), isTrue);
      expect(has(c30, '10.0.0.8'), isFalse);
      expect(has(p('10.0.0.5', 32), '10.0.0.5'), isTrue);
      expect(has(p('10.0.0.5', 32), '10.0.0.6'), isFalse);
      expect(c24.contains(InternetAddress('::1')), isFalse);
    });

    test('Ungültige Präfixlänge oder IPv6 → Fehler', () {
      expect(
        () => NetPath(way: NetWay.wifi, address: InternetAddress('10.0.0.1'), prefixLength: 0),
        throwsArgumentError,
      );
      expect(
        () => NetPath(way: NetWay.wifi, address: InternetAddress('10.0.0.1'), prefixLength: 33),
        throwsArgumentError,
      );
      expect(
        () => NetPath(way: NetWay.wifi, address: InternetAddress('fe80::1'), prefixLength: 64),
        throwsArgumentError,
      );
    });
  });

  test('Weg noch da: gleiche Adresse und passende Art', () {
    final NetPath wifi = wifiPath(<LocalInterface>[nic('192.168.1.7', Transport.wifi)], policy)!;
    expect(pathStillUp(wifi, <LocalInterface>[nic('192.168.1.7', Transport.wifi)]), isTrue);
    expect(pathStillUp(wifi, <LocalInterface>[nic('192.168.1.8', Transport.wifi)]), isFalse);
    expect(pathStillUp(wifi, <LocalInterface>[nic('192.168.1.7', Transport.hotspot)]), isFalse);
    expect(pathStillUp(wifi, const <LocalInterface>[]), isFalse);
  });
}
