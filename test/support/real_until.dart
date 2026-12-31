// WHAT: Widget-Tests mit echten Datei- und Netzzugriffen: lässt sie laufen, bis eine Bedingung stimmt.
// WHY: im Widget-Test steht die Uhr; jeder Zugriff kommt erst mit dem nächsten `pump` im Code an.

import 'package:flutter_test/flutter_test.dart';

/// Lässt echte Datei- und Netzzugriffe laufen, bis [done] stimmt.
/// WHY in kleinen Schritten: ein Ablauf besteht aus vielen Zugriffen hintereinander.
Future<void> realUntil(WidgetTester tester, bool Function() done) async {
  for (int i = 0; i < 2000 && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done(), isTrue, reason: 'Bedingung nach 20 s nicht erfüllt');
}
