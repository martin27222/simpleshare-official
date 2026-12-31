// WHAT: Port-Wahl des Direkt-Servers (PLAN D27): feste Ersatz-Ports statt Zufall.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/ports.dart';

void main() {
  test('feste Ports: Standard-Port und die nächsten zwei', () {
    expect(config.directPortCount, 3);
    expect(standardPorts(47115), <int>[47115, 47116, 47117]);
  });

  test('beim Öffnen: zuletzt benutzter Port zuerst, dann die festen, zuletzt ein beliebiger', () {
    expect(bindOrder(last: 47116, base: 47115), <int>[47116, 47115, 47117, 0]);
    expect(bindOrder(last: 51000, base: 47115), <int>[51000, 47115, 47116, 47117, 0]);
  });

  test('Basis 0 (Tests): nur „beliebiger freier"', () {
    expect(standardPorts(0), <int>[0]);
    expect(bindOrder(last: 0, base: 0), <int>[0]);
  });
}
