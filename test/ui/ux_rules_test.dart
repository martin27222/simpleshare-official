// WHAT: Harte UX-Regeln (UX_HARD.md) über die gemeinsamen Bausteine: Tasten, Unterseiten, Design, Lizenzen.
// WHY über die Bausteine statt je Bildschirm: die Tasten liegen einmal über dem Navigator (`AppKeys`),
// jede Taste kommt aus `AppKey` (Verbot in ux_check.json) – was hier gilt, gilt auf jeder Seite.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/webdav/client.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/licenses.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/undo.dart';

int _settingsPressed = 0;
UndoQueue _undo = UndoQueue();

/// Wie die App (app.dart): Tasten über dem Navigator; Startseite mit Knopf, der eine Unterseite mit
/// Textfeld und Dialog-Knopf öffnet.
Widget _host() => MaterialApp(
  navigatorKey: _navigator,
  builder: (BuildContext context, Widget? child) => UndoScope(
    queue: _undo,
    child: AppKeys(
      navigator: _navigator,
      onSettings: () => _settingsPressed++,
      undo: _undo,
      child: child,
    ),
  ),
  home: Builder(
    builder: (BuildContext context) => Scaffold(
      body: TextButton(
        onPressed: () => openScreen<void>(
          context,
          (BuildContext context) => Scaffold(
            body: Column(
              children: <Widget>[
                const Text('Unterseite'),
                const TextField(key: Key('field')),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(content: Text('Dialog')),
                  ),
                  child: const Text('Dialog öffnen'),
                ),
              ],
            ),
          ),
        ),
        child: const Text('öffnen'),
      ),
    ),
  ),
);

final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();

Future<void> _openSub(WidgetTester tester) async {
  _settingsPressed = 0;
  await tester.pumpWidget(_host());
  await tester.tap(find.text('öffnen'));
  await tester.pumpAndSettle();
  expect(find.text('Unterseite'), findsOneWidget);
}

Future<void> _esc(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

int _blocked = 0;

/// Seite mit einem Eintrag, der sich mit Rückgängig sperren lässt (wie `devices_screen.dart`),
/// einem Textfeld und Knöpfen, die einen Fehler auslösen.
Widget _undoHost() {
  _undo = UndoQueue();
  _blocked = 0;
  return MaterialApp(
    navigatorKey: _navigator,
    builder: (BuildContext context, Widget? child) => UndoScope(
      queue: _undo,
      child: AppKeys(navigator: _navigator, onSettings: () {}, undo: _undo, child: child),
    ),
    home: Builder(
      builder: (BuildContext context) => Scaffold(
        body: Column(
          children: <Widget>[
            if (!UndoScope.of(context).isPending('block:a'))
              TextButton(
                onPressed: () => UndoScope.of(context).schedule(
                  context,
                  key: 'block:a',
                  message: 'Gerät A gesperrt.',
                  run: () async => _blocked++,
                ),
                child: const Text('Gerät A sperren'),
              ),
            const TextField(key: Key('field')),
            TextButton(
              onPressed: () => runShown(
                context,
                () => Future<void>.error(StateError("geheim: path = '/home/max/Urlaub.jpg'")),
              ),
              child: const Text('Programmfehler'),
            ),
            TextButton(
              onPressed: () =>
                  runShown(context, () => Future<void>.error(const WebDavAuthException('401'))),
              child: const Text('Passwort falsch'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _block(WidgetTester tester) async {
  await tester.tap(find.text('Gerät A sperren'));
  await tester.pump();
  expect(find.text('Gerät A sperren'), findsNothing, reason: 'sofort ausgeblendet');
  expect(find.text('Gerät A gesperrt.'), findsOneWidget);
}

Future<void> _pressUndoKey(WidgetTester tester, LogicalKeyboardKey modifier) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

void main() {
  // ux-regel: L1 K8
  testWidgets('Esc verlässt eine Unterseite, auch nach Klick neben ein Textfeld', (
    WidgetTester tester,
  ) async {
    await _openSub(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    await _esc(tester);
    expect(find.text('Unterseite'), findsNothing);
    expect(find.text('öffnen'), findsOneWidget);
  });

  testWidgets('Esc wirkt auch, während das Textfeld den Fokus hat', (WidgetTester tester) async {
    await _openSub(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    await _esc(tester);
    expect(find.text('Unterseite'), findsNothing);
  });

  // ux-regel: L2
  testWidgets('Esc schließt zuerst den Dialog, dann erst die Seite', (WidgetTester tester) async {
    await _openSub(tester);
    await tester.tap(find.text('Dialog öffnen'));
    await tester.pumpAndSettle();
    await _esc(tester);
    expect(find.text('Dialog'), findsNothing);
    expect(find.text('Unterseite'), findsOneWidget);
    await _esc(tester);
    expect(find.text('Unterseite'), findsNothing);
  });

  testWidgets('Esc wirkt auch, wenn die Seite selbst den Fokus hat', (WidgetTester tester) async {
    await _openSub(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.pump();
    FocusManager.instance.primaryFocus!.unfocus(
      disposition: UnfocusDisposition.previouslyFocusedChild,
    );
    await tester.pump();
    await _esc(tester);
    expect(find.text('Unterseite'), findsNothing);
  });

  testWidgets('Esc auf dem Startbildschirm tut nichts', (WidgetTester tester) async {
    await tester.pumpWidget(_host());
    await _esc(tester);
    expect(find.text('öffnen'), findsOneWidget);
  });

  // ux-regel: K3 K8
  for (final LogicalKeyboardKey modifier in <LogicalKeyboardKey>[
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.controlLeft,
  ]) {
    testWidgets('Cmd/Ctrl+, löst „Einstellungen" auf einer Unterseite aus, auch ohne Fokus '
        '(${modifier.keyLabel})', (WidgetTester tester) async {
      await _openSub(tester);
      await tester.tap(find.byKey(const Key('field')));
      await tester.pump();
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(modifier);
      expect(_settingsPressed, 1);
    });
  }

  // ux-regel: K3
  test('Tasten der Standard-Tabelle', () {
    // WHY als Tupel: SingleActivator vergleicht nicht nach Wert.
    List<(LogicalKeyboardKey, bool, bool)> keys(AppKey key) =>
        key.activators.map((SingleActivator a) => (a.trigger, a.meta, a.control)).toList();
    expect(keys(AppKey.settings), <(LogicalKeyboardKey, bool, bool)>[
      (LogicalKeyboardKey.comma, true, false),
      (LogicalKeyboardKey.comma, false, true),
    ]);
    expect(keys(AppKey.leave), <(LogicalKeyboardKey, bool, bool)>[
      (LogicalKeyboardKey.escape, false, false),
    ]);
    // WHY: eine gehaltene Enter-Taste darf nicht durch mehrere Schritte laufen.
    for (final AppKey key in AppKey.values) {
      expect(
        key.activators.every((SingleActivator a) => !a.includeRepeats),
        isTrue,
        reason: '$key',
      );
    }
  });

  // ux-regel: K1 K2
  test('Tooltip nennt die Taste: Mac mit Symbol, sonst in Worten, am Handy ohne', () {
    expect(withKey('Einstellungen', AppKey.settings, TargetPlatform.macOS), 'Einstellungen (⌘,)');
    expect(withKey('Settings', AppKey.settings, TargetPlatform.linux), 'Settings (Ctrl+,)');
    expect(withKey('Settings', AppKey.settings, TargetPlatform.windows), 'Settings (Ctrl+,)');
    expect(withKey('Settings', AppKey.settings, TargetPlatform.android), 'Settings');
    expect(keyLabel(AppKey.leave, TargetPlatform.macOS), 'Esc');
  });

  // ux-regel: C1
  test('Farbschema ist neutral (kein Akzent), hell wie dunkel', () {
    for (final Brightness brightness in Brightness.values) {
      final ColorScheme scheme = appTheme(brightness).colorScheme;
      for (final Color color in <Color>[
        scheme.primary,
        scheme.secondary,
        scheme.tertiary,
        scheme.surface,
        scheme.primaryContainer,
      ]) {
        expect(HSLColor.fromColor(color).saturation, lessThan(0.05), reason: '$brightness $color');
      }
    }
  });

  // ux-regel: S3
  test('Design: Voreinstellung System, wird gespeichert, ältere Dateien ohne Feld → System', () {
    final AppSettings defaults = AppSettings.defaults(DevicePlatform.linux);
    expect(defaults.theme, ThemeChoice.system);
    final AppSettings dark = AppSettings.fromJson(
      defaults.copyWith(theme: ThemeChoice.dark).toJson(),
      DevicePlatform.linux,
    );
    expect(dark.theme, ThemeChoice.dark);
    final Map<String, Object?> old = defaults.toJson()..remove('theme');
    expect(AppSettings.fromJson(old, DevicePlatform.linux).theme, ThemeChoice.system);
    expect(themeModeOf(ThemeChoice.system), ThemeMode.system);
    expect(themeModeOf(ThemeChoice.light), ThemeMode.light);
    expect(themeModeOf(ThemeChoice.dark), ThemeMode.dark);
  });

  // ux-regel: S4
  test('Statistik (Tempo, Dauer, Zeitaufteilung) ist standardmäßig aus', () {
    for (final DevicePlatform platform in DevicePlatform.values) {
      final AppSettings defaults = AppSettings.defaults(platform);
      expect(defaults.showTransferDetails, isFalse);
      expect(defaults.showStageTimes, isFalse);
    }
  });

  test('Lizenzseite zeigt Wortliste und Browser-Krypto, jeden Eintrag nur einmal', () async {
    registerOwnLicenses();
    registerOwnLicenses();
    final List<LicenseEntry> all = await LicenseRegistry.licenses.toList();
    final List<String> packages = all.expand((LicenseEntry e) => e.packages).toList();
    expect(packages.where((String p) => p == 'EFF Large Wordlist for Passphrases'), hasLength(1));
    expect(packages.where((String p) => p == '@noble/ciphers'), hasLength(1));
  });

  // ux-regel: D1
  testWidgets('Rückgängig: Eintrag sofort weg, Aktion erst nach 5 s', (WidgetTester tester) async {
    await tester.pumpWidget(_undoHost());
    await _block(tester);
    await tester.pump(config.undoDelay - const Duration(milliseconds: 100));
    expect(_blocked, 0);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(_blocked, 1);
    expect(find.text('Gerät A gesperrt.'), findsNothing);
    expect(_undo.canUndo, isFalse);
  });

  testWidgets('Rückgängig per Knopf: nichts ausgeführt, Eintrag wieder da; Knopf nennt Taste', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_undoHost());
    await _block(tester);
    expect(find.text('Rückgängig (⌘Z)'), findsNothing);
    expect(find.text('Undo (⌘Z)'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500)); // WHY: Leiste fährt erst ein.
    await tester.tap(find.text('Undo (⌘Z)'));
    await tester.pumpAndSettle();
    await tester.pump(config.undoDelay * 2);
    expect(_blocked, 0);
    expect(find.text('Gerät A sperren'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Neue Rückgängig-Aktion oder App im Hintergrund: Wartendes läuft sofort', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_undoHost());
    await _block(tester);
    _undo.commitAll();
    await tester.pump();
    expect(_blocked, 1);
    expect(_undo.canUndo, isFalse);
    await _pressUndoKey(tester, LogicalKeyboardKey.controlLeft);
    expect(_blocked, 1, reason: 'Laufendes lässt sich nicht mehr zurücknehmen');
  });

  // ux-regel: D1 K3
  for (final LogicalKeyboardKey modifier in <LogicalKeyboardKey>[
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.controlLeft,
  ]) {
    testWidgets('Cmd/Ctrl+Z wirkt wie der Knopf (${modifier.keyLabel})', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(_undoHost());
      await _block(tester);
      await _pressUndoKey(tester, modifier);
      await tester.pump(config.undoDelay * 2);
      expect(_blocked, 0);
      expect(find.text('Gerät A sperren'), findsOneWidget);
    });
  }

  testWidgets('Cmd/Ctrl+Z im Textfeld: dessen eigenes Rückgängig, die Sperre läuft weiter', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_undoHost());
    await _block(tester);
    await tester.tap(find.byKey(const Key('field')));
    await tester.enterText(find.byKey(const Key('field')), 'abc');
    await tester.pump();
    await _pressUndoKey(tester, LogicalKeyboardKey.controlLeft);
    expect(_undo.canUndo, isTrue);
    await tester.pump(config.undoDelay * 2);
    expect(_blocked, 1);
  });

  // ux-regel: E1
  testWidgets('Echter Fehler: Alltagstext mit Nummer, Technik nur im Protokoll', (
    WidgetTester tester,
  ) async {
    ErrorLog.resetForTest();
    await tester.pumpWidget(_undoHost());
    await tester.tap(find.text('Programmfehler'));
    await tester.pump();
    final ErrorEntry entry = ErrorLog.entries.single;
    expect(find.text('That did not work.  Try again.  (Error ${entry.code})'), findsOneWidget);
    expect(find.textContaining('geheim'), findsNothing);
    expect(entry.message, contains('geheim'));
    expect(entry.message, isNot(contains('Urlaub')));
  });

  // ux-regel: E3
  testWidgets('Eingabefehler: sagt, was zu ändern ist, ohne Nummer und ohne Eintrag', (
    WidgetTester tester,
  ) async {
    ErrorLog.resetForTest();
    await tester.pumpWidget(_undoHost());
    await tester.tap(find.text('Passwort falsch'));
    await tester.pump();
    expect(find.text('User or app password wrong.'), findsOneWidget);
    expect(ErrorLog.entries, isEmpty);
  });

  // ux-regel: K4 L4
  group('Formular-Tasten', () {
    int submitted = 0;
    int cancelled = 0;
    Widget form({required bool enabled, AppKey key = AppKey.confirm}) {
      submitted = 0;
      cancelled = 0;
      final VoidCallback? submit = enabled ? () => submitted++ : null;
      return MaterialApp(
        home: Scaffold(
          body: FormKeys(
            submit: submit,
            submitKey: key,
            cancel: () => cancelled++,
            child: Column(
              children: <Widget>[
                const TextField(key: Key('field')),
                TextButton(key: const Key('other'), onPressed: () {}, child: const Text('Andere')),
                FilledButton(onPressed: submit, child: const Text('Hinzufügen')),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('Enter im Feld = Hauptknopf; Esc = Abbrechen', (WidgetTester tester) async {
      await tester.pumpWidget(form(enabled: true));
      await tester.tap(find.byKey(const Key('field')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submitted, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(cancelled, 1);
    });

    testWidgets('Enter auch ohne Fokus; nicht, wenn ein anderer Knopf den Fokus hat', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(form(enabled: true));
      await tester.tap(find.byKey(const Key('field')));
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submitted, 1);
      Focus.of(tester.element(find.text('Andere'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submitted, 1);
    });

    testWidgets('Gesperrter Knopf: Taste tut nichts', (WidgetTester tester) async {
      await tester.pumpWidget(form(enabled: false));
      await tester.tap(find.byKey(const Key('field')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submitted, 0);
    });

    testWidgets('Größeres Formular: Cmd/Ctrl+Enter, Enter allein nicht', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(form(enabled: true, key: AppKey.save));
      await tester.tap(find.byKey(const Key('field')));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(submitted, 0);
      for (final LogicalKeyboardKey modifier in <LogicalKeyboardKey>[
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.controlLeft,
      ]) {
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(modifier);
      }
      expect(submitted, 2);
    });

    test('Tasten im Tooltip: Mac ⌘↵, sonst Ctrl+Enter bzw. Enter', () {
      expect(withKey('Speichern', AppKey.save, TargetPlatform.macOS), 'Speichern (⌘↵)');
      expect(withKey('Save', AppKey.save, TargetPlatform.linux), 'Save (Ctrl+Enter)');
      expect(withKey('Add', AppKey.confirm, TargetPlatform.windows), 'Add (Enter)');
      expect(withKey('Add', AppKey.confirm, TargetPlatform.macOS), 'Add (↵)');
    });
  });

  // ux-regel: F4
  testWidgets('Gefaltet: Link nennt den Inhalt; offen bei Wert, bleibt offen beim Zurücksetzen', (
    WidgetTester tester,
  ) async {
    Widget fold(bool hasValue) => MaterialApp(
      home: Scaffold(
        body: FoldSection(
          label: 'Größengrenzen: Nachfrage',
          hasValue: hasValue,
          children: const <Widget>[Text('Nachfrage ab')],
        ),
      ),
    );
    await tester.pumpWidget(fold(false));
    expect(find.text('Nachfrage ab'), findsNothing);
    await tester.tap(find.text('Größengrenzen: Nachfrage'));
    await tester.pump();
    expect(find.text('Nachfrage ab'), findsOneWidget);

    await tester.pumpWidget(Container());
    await tester.pumpWidget(fold(true));
    expect(find.text('Nachfrage ab'), findsOneWidget);
    await tester.pumpWidget(fold(false));
    expect(find.text('Nachfrage ab'), findsOneWidget, reason: 'klappt nicht unter dem Finger weg');
  });

  // ux-regel: M1
  testWidgets('Knöpfe: am Desktop so schmal wie der Inhalt, am Handy volle Breite', (
    WidgetTester tester,
  ) async {
    Future<double> width(TargetPlatform platform) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform),
          home: Scaffold(
            body: SizedBox(
              width: 600,
              child: ButtonRow(
                children: <Widget>[FilledButton(onPressed: () {}, child: const Text('OK'))],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(); // WHY: MaterialApp blendet ein neues Theme über.
      return tester.getSize(find.byType(FilledButton)).width;
    }

    expect(await width(TargetPlatform.android), 600);
    expect(await width(TargetPlatform.macOS), lessThan(150));
    expect(await width(TargetPlatform.linux), lessThan(150));
  });

  // ux-regel: K1
  testWidgets('Zurück-Knopf einer Unterseite nennt Esc', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.linux),
        home: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => openScreen<void>(
              context,
              (_) => const Scaffold(appBar: ScreenBar(title: Text('Unterseite'))),
            ),
            child: const Text('öffnen'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('öffnen'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Back (Esc)'), findsOneWidget);
    await tester.tap(find.byTooltip('Back (Esc)'));
    await tester.pumpAndSettle();
    expect(find.text('Unterseite'), findsNothing);
  });
}
