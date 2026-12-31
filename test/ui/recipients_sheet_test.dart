// WHAT: Freunde in der Empfängerliste nur, solange direkt erreichbar (PLAN D45 E8).
// WHY: eigener Test: die Auswahl ist eine reine Funktion, ohne Knoten und Netz prüfbar.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/ui/recipients_sheet.dart';

Friend _friend(String name) => Friend(
  device: TrustedDevice(
    id: randomId(),
    name: name,
    platform: DevicePlatform.linux,
    publicKey: randomBytes(32),
  ),
  master: randomBytes(32),
  addedAt: DateTime.utc(2026),
  alwaysAccept: false,
  pairedBy: randomId(),
  devices: const <TrustedDevice>[],
  devicesAt: null,
);

void main() {
  test('nur Freunde mit frischem Weg, nach Name', () {
    final Friend zora = _friend('Zora');
    final Friend anna = _friend('Anna');
    final Friend away = _friend('Weg');
    final Friend stale = _friend('Alt');
    const DirectRoute route = DirectRoute(ip: '192.168.1.5', port: 4000, kind: AddressKind.lan);
    final Map<String, List<DirectRoute>> routes = <String, List<DirectRoute>>{
      zora.id: const <DirectRoute>[route],
      anna.id: const <DirectRoute>[route],
      // Bekannt, aber kein frischer Weg mehr.
      stale.id: const <DirectRoute>[],
    };
    expect(
      onlineFriends(<Friend>[zora, away, stale, anna], routes).map((Friend f) => f.device.name),
      <String>['Anna', 'Zora'],
    );
  });
}
