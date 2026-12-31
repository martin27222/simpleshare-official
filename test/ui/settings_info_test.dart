// WHAT: Einstellungen › Fehler (UX E4): zwei gleich gebaute Zeilen, Kopieren mit Version und Gerätetyp, Leeren mit Rückgängig, Schalter des Debug-Logs.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/debug_log.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/group/group_setup.dart' as setup;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/app.dart';
import 'package:simpleshare/ui/settings_info.dart';

import '../support/fake_port.dart';
import '../support/harness.dart';
import '../support/real_until.dart';
import '../support/world.dart';

void main() {
  test('Zustand des Debug-Logs: aus, heute, morgen', () {
    const Strings s = StringsDe();
    final DateTime now = DateTime(2026, 12, 29, 9);
    expect(debugLogStateText(s, null, now), 'Aus');
    expect(debugLogStateText(s, DateTime(2026, 12, 29, 13, 12), now), 'An bis 13:12');
    expect(debugLogStateText(s, DateTime(2026, 12, 30, 9), now), 'An bis morgen 09:00');
  });

  // ux-regel: E4
  testWidgets(
    'Abschnitt Fehler: zwei Zeilen gleich gebaut, ohne Symbole; Kopieren, Leeren, Schalter',
    (WidgetTester tester) async {
      tester.binding.platformDispatcher.localesTestValue = <Locale>[const Locale('de')];
      addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
      late FakePlatform platform;
      await tester.runAsync(() async {
        HttpOverrides.global = null;
        final LocalStore store = await tempStore();
        platform = FakePlatform(store.root, kind: DevicePlatform.macos);
        await setup.createLocalGroup(
          deviceName: 'Mac',
          platform: DevicePlatform.macos,
          store: store,
          secrets: platform.secrets,
          clock: () => DateTime.now().toUtc(),
        );
      });
      final AppController controller = AppController(
        platform: platform,
        clock: () => DateTime.now().toUtc(),
        policy: testPolicy,
        directPort: 0,
        chunkBytes: testChunkBytes,
      );
      await tester.runAsync(controller.start);
      await tester.pumpWidget(SimpleShareApp(controller: controller, fastCrypto: false));
      await realUntil(tester, () => find.text('Datei senden').evaluate().isNotEmpty);
      ErrorLog.record(StateError('x'), null, flow: 'test');

      await tester.tap(find.byTooltip('Einstellungen'));
      await tester.pumpAndSettle();
      final Finder list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Debug-Log'), 200, scrollable: list);
      await tester.pumpAndSettle();
      expect(find.text('Fehler'), findsOneWidget);
      expect(find.byTooltip('Fehler und Debug-Log'), findsOneWidget); // ⓘ mit Datenschutz-Hinweis

      Finder row(String title) =>
          find.ancestor(of: find.text(title), matching: find.byType(ListTile));
      for (final String title in <String>['Fehlerprotokoll', 'Debug-Log']) {
        expect(find.descendant(of: row(title), matching: find.text('Kopieren')), findsOneWidget);
        expect(find.descendant(of: row(title), matching: find.text('Leeren')), findsOneWidget);
        expect(find.descendant(of: row(title), matching: find.byType(Icon)), findsNothing);
      }
      expect(
        find.descendant(of: row('Fehlerprotokoll'), matching: find.byType(Switch)),
        findsNothing,
      );
      expect(find.text('1 Eintrag · ${config.errorLogMaxAge.inDays} Tage'), findsOneWidget);
      expect(find.text('Aus'), findsOneWidget);

      // Kopieren: App-Version und Gerätetyp zuerst.
      await tester.tap(
        find.descendant(of: row('Fehlerprotokoll'), matching: find.text('Kopieren')),
      );
      await realUntil(tester, () => platform.clipboardText != null);
      expect(platform.clipboardText, startsWith('SimpleShare - · macos\n\n'));
      expect(platform.clipboardText, contains('StateError'));

      // Leeren mit Rückgängig (D1): sofort 0, gelöscht erst nach der Frist.
      await tester.tap(find.descendant(of: row('Fehlerprotokoll'), matching: find.text('Leeren')));
      await tester.pump();
      expect(find.text('0 Einträge · ${config.errorLogMaxAge.inDays} Tage'), findsOneWidget);
      expect(ErrorLog.entries, hasLength(1));
      await tester.pump(config.undoDelay + const Duration(seconds: 1));
      await realUntil(tester, () => ErrorLog.entries.isEmpty);

      // Schalter: an bis in 24 h, aus löscht.
      await tester.tap(find.descendant(of: row('Debug-Log'), matching: find.byType(Switch)));
      await realUntil(tester, () => DebugLog.until != null);
      await tester.pump();
      expect(find.textContaining('An bis '), findsOneWidget);
      await tester.tap(find.descendant(of: row('Debug-Log'), matching: find.byType(Switch)));
      await realUntil(tester, () => DebugLog.until == null);

      // WHY im Test beenden: im Abbau (Test-Uhr) endete das Beenden des Knotens nie.
      bool closed = false;
      unawaited(controller.shutdown().then<void>((_) => closed = true));
      await realUntil(tester, () => closed);
    },
  );
}
