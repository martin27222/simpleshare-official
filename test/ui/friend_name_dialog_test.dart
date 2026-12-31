// WHAT: Dialog „Umbenennen“ eines Freundes (PLAN D45): Enter speichert, leerer Name bleibt im Dialog.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/ui/friends_section.dart';

String? _result = 'nie geschlossen';

Widget _host() => MaterialApp(
  home: Builder(
    builder: (BuildContext context) => TextButton(
      onPressed: () async => _result = await showDialog<String>(
        context: context,
        builder: (_) => const FriendNameDialog(initial: 'Ben'),
      ),
      child: const Text('öffnen'),
    ),
  ),
);

Future<void> _open(WidgetTester tester) async {
  _result = 'nie geschlossen';
  await tester.pumpWidget(_host());
  await tester.tap(find.text('öffnen'));
  await tester.pumpAndSettle();
}

void main() {
  // UX K4 (Enter löst den Hauptknopf aus); kein Nachweis-Kommentar, solange K4 für andere Formulare
  // als Ausnahme offen ist (ux_check.json).
  testWidgets('Enter speichert den getippten Namen (ohne Leerzeichen am Rand)', (
    WidgetTester tester,
  ) async {
    await _open(tester);
    await tester.enterText(find.byKey(const ValueKey<String>('friend-name-field')), ' Benni ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_result, 'Benni');
  });

  // ux-regel: E3 – leerer Name ist ein Eingabefehler: Hinweis am Feld, keine Fehlernummer.
  testWidgets('leerer Name: Dialog bleibt offen und sagt, was fehlt', (WidgetTester tester) async {
    await _open(tester);
    await tester.enterText(find.byKey(const ValueKey<String>('friend-name-field')), '   ');
    await tester.tap(find.byKey(const ValueKey<String>('friend-name-save')));
    await tester.pumpAndSettle();
    expect(find.byType(FriendNameDialog), findsOneWidget);
    expect(find.textContaining('64'), findsOneWidget);
    expect(_result, 'nie geschlossen');
  });

  testWidgets('Esc bricht ab', (WidgetTester tester) async {
    await _open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_result, isNull);
  });
}
