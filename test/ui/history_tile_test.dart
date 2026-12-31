// WHAT: Verlauf: Zeitaufteilung je Übertragung erscheint nur mit der Einstellung.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/progress.dart';
import 'package:simpleshare/ui/activity_list.dart';

const String mac = '22222222222222222222222222222222';

HistoryEntry entry({List<WayFailure> wayFailures = const <WayFailure>[]}) => HistoryEntry(
  itemId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  direction: HistoryDirection.sent,
  outcome: HistoryOutcome.delivered,
  kind: ItemKind.file,
  clipboard: false,
  name: 'film.mp4',
  size: 80 * 1000 * 1000,
  peers: const <String>[mac],
  at: DateTime.utc(2026, 12, 6, 7),
  transfers: const <String, TransferRecord>{
    mac: TransferRecord(
      way: TransferWay.wifi,
      duration: Duration(seconds: 8),
      stages: <TransferStage, Duration>{
        TransferStage.prepare: Duration(seconds: 3),
        TransferStage.read: Duration(seconds: 1),
        TransferStage.encrypt: Duration(seconds: 2),
      },
    ),
  },
  failure: null,
  wayFailures: wayFailures,
  friendId: null,
);

Future<void> show(
  WidgetTester tester, {
  required bool stages,
  List<WayFailure> wayFailures = const <WayFailure>[],
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: HistoryTile(
        entry: entry(wayFailures: wayFailures),
        nameOf: (String id, String? friendId) => 'Mac',
        details: true,
        stages: stages,
      ),
    ),
  ),
);

void main() {
  testWidgets('Zeitaufteilung mit Anteil; Vorbereiten ohne Anteil; Rest = Netz', (
    WidgetTester tester,
  ) async {
    await show(tester, stages: true);
    expect(
      find.textContaining(
        'Prepare 3.0 s · Read 1.0 s (13 %) · Encrypt 2.0 s (25 %) · Network + other side 5.0 s (63 %)',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('10.0 MB/s'), findsOneWidget);
  });

  testWidgets('ohne Einstellung keine Zeitaufteilung', (WidgetTester tester) async {
    await show(tester, stages: false);
    expect(find.textContaining('Encrypt'), findsNothing);
    expect(find.textContaining('10.0 MB/s'), findsOneWidget);
  });

  testWidgets('gescheiterter Direktweg erscheint mit der Zeitaufteilung', (
    WidgetTester tester,
  ) async {
    const List<WayFailure> failures = <WayFailure>[
      WayFailure(
        deviceId: mac,
        way: TransferWay.wifi,
        fault: DirectFault(step: DirectStep.chunk, problem: DirectProblem.timeout, chunk: 12),
      ),
    ];
    await show(tester, stages: true, wayFailures: failures);
    expect(find.textContaining('Wi-Fi: timeout at chunk 12'), findsOneWidget);
    await show(tester, stages: false, wayFailures: failures);
    expect(find.textContaining('timeout'), findsNothing);
  });
}
