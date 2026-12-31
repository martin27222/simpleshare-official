// WHAT: Detailansicht eines Wegs und Entscheidung über eine Adress-Eingabe (PLAN D23, D24).

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/way_details.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/protocol/models.dart';

const PeerPolicy live = PeerPolicy(allowLoopback: false);

void main() {
  group('Eingabe in der Detailansicht', () {
    String step(String text, AddressKind way) => switch (planAddressInput(text, way, live)) {
      AddFixed(:final String ip) => 'fest $ip',
      SearchRange(:final AddressRange range) => 'suche ${range.prefix}',
      Reject(:final RejectReason reason) => reason.name,
    };

    test('WLAN: Adresse eintragen, Bereich durchsuchen, Tailnet-Adresse ablehnen', () {
      expect(step('192.168.1.20', AddressKind.lan), 'fest 192.168.1.20');
      expect(step('192.168.1.*', AddressKind.lan), 'suche 192.168.1');
      expect(step('100.64.0.5', AddressKind.lan), RejectReason.otherWay.name);
      expect(step('8.8.8.8', AddressKind.lan), RejectReason.invalid.name);
    });

    test('Tailnet: nur Tailnet-Adressen, kein Bereich', () {
      expect(step('100.64.0.5', AddressKind.tailnet), 'fest 100.64.0.5');
      expect(step('192.168.1.20', AddressKind.tailnet), RejectReason.otherWay.name);
      expect(step('192.168.1.*', AddressKind.tailnet), RejectReason.noRangeOnTailnet.name);
    });

    test('Weg zu Adress-Art', () {
      expect(Way.direct(AddressKind.lan), Way.lan);
      expect(Way.direct(AddressKind.tailnet), Way.tailnet);
      expect(Way.webdav.kind, isNull);
    });
  });

  group('Angaben je Weg', () {
    final DateTime t0 = DateTime.utc(2026, 3, 1, 12);
    DirectRoute lan(String ip) => DirectRoute(ip: ip, port: 5000, kind: AddressKind.lan);
    AddressCheck check(String ip, {required bool ok, required int minute}) => AddressCheck(
      route: lan(ip),
      checkedAt: t0.add(Duration(minutes: minute)),
      ok: ok,
    );

    test('aktuelle Adresse, gemerkte Adressen mit Zeitpunkten, nur Adressen dieses Wegs', () {
      final DeviceAddresses addresses = DeviceAddresses.none
          .withFixed(<String>['10.0.0.2'])
          .withVerified(lan('192.168.1.3'), t0)
          .withVerified(
            const DirectRoute(ip: '100.100.1.1', port: 5000, kind: AddressKind.tailnet),
            t0,
          );
      final List<AddressCheck> checks = <AddressCheck>[
        check('192.168.1.3', ok: true, minute: 2),
        check('10.0.0.2', ok: false, minute: 1),
      ];
      final DirectWayDetails details = directWayDetails(
        kind: AddressKind.lan,
        addresses: addresses,
        checks: checks,
        isFresh: (DirectRoute r) => r.ip == '192.168.1.3',
        policy: live,
      );
      expect(details.status, checks.first);
      expect(details.current?.route.ip, '192.168.1.3');
      expect(details.rows.map((AddressRow r) => r.ip), <String>['10.0.0.2', '192.168.1.3']);
      expect(details.rows.first.fixed, isTrue);
      expect(details.rows.first.confirmedAt, isNull);
      expect(details.rows.first.lastCheck?.ok, isFalse);
      expect(details.rows.last.confirmedAt, t0);
    });

    test('alte Adresse scheitert nach der richtigen: Status bleibt „erreichbar"', () {
      final List<AddressCheck> checks = <AddressCheck>[
        check('192.168.1.38', ok: false, minute: 3),
        check('192.168.1.45', ok: true, minute: 2),
      ];
      final DirectWayDetails details = directWayDetails(
        kind: AddressKind.lan,
        addresses: DeviceAddresses.none,
        checks: checks,
        isFresh: (DirectRoute r) => r.ip == '192.168.1.45',
        policy: live,
      );
      expect(details.status, checks.last);
      expect(details.status?.ok, isTrue);
    });

    test('kein frischer Erfolg: Status = neueste Prüfung', () {
      final List<AddressCheck> checks = <AddressCheck>[
        check('192.168.1.38', ok: false, minute: 3),
        check('192.168.1.45', ok: true, minute: 2),
      ];
      final DirectWayDetails details = directWayDetails(
        kind: AddressKind.lan,
        addresses: DeviceAddresses.none,
        checks: checks,
        isFresh: (DirectRoute _) => false,
        policy: live,
      );
      expect(details.status, checks.first);
    });

    test('nicht mehr frisch → keine aktuelle Adresse; nie geprüft → kein Status', () {
      final DirectWayDetails details = directWayDetails(
        kind: AddressKind.tailnet,
        addresses: DeviceAddresses.none,
        checks: const <AddressCheck>[],
        isFresh: (DirectRoute _) => false,
        policy: live,
      );
      expect(details.status, isNull);
      expect(details.current, isNull);
      expect(details.rows, isEmpty);
    });
  });
}
