// WHAT: Fortschritt im Speicher: Start, Zählen, Ende mit Dauer, überholte Versuche.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/sync/progress.dart';

void main() {
  DateTime now = DateTime.utc(2026, 12, 5, 12);
  late TransferMonitor monitor;

  setUp(() => monitor = TransferMonitor(clock: () => now));
  tearDown(() => monitor.dispose());

  TransferTicket begin({int alreadyDone = 0}) => monitor.begin(
    itemId: 'item-1',
    direction: TransferDirection.send,
    way: TransferWay.wifi,
    total: 1000,
    alreadyDone: alreadyDone,
  );

  test('zählt ab dem schon vorhandenen Teil; Ende liefert Weg und Dauer', () {
    final TransferTicket t = begin(alreadyDone: 200);
    t.add(300);
    expect(monitor.live['item-1']!.fraction, 0.5);
    now = now.add(const Duration(seconds: 3));
    expect(t.end(), const TransferRecord(way: TransferWay.wifi, duration: Duration(seconds: 3)));
    expect(monitor.live, isEmpty);
  });

  test('neuer Versuch ersetzt den alten; der alte ändert danach nichts mehr', () {
    final TransferTicket old = begin();
    final TransferTicket fresh = monitor.begin(
      itemId: 'item-1',
      direction: TransferDirection.send,
      way: TransferWay.webdav,
      total: 1000,
    );
    old.add(500);
    old.abort();
    expect(monitor.live['item-1']!.way, TransferWay.webdav);
    expect(monitor.live['item-1']!.done, 0);
    fresh.abort();
    expect(monitor.live, isEmpty);
  });

  test('abort nach end ist ohne Wirkung (für finally)', () {
    final TransferTicket t = begin();
    t.end();
    t.abort();
    expect(monitor.live, isEmpty);
  });

  test('Start und Ende melden sofort, Fortschritt gebündelt', () async {
    int changes = 0;
    monitor.changes.listen((_) => changes++);
    final TransferTicket t = begin();
    await Future<void>.delayed(Duration.zero);
    expect(changes, 1);
    for (int i = 0; i < 10; i++) {
      t.add(10);
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(changes, 2);
    t.end();
    await Future<void>.delayed(Duration.zero);
    expect(changes, 3);
  });

  test('Verlauf: transfers rund um JSON; fehlendes Feld = leer', () {
    const Map<String, TransferRecord> t = <String, TransferRecord>{
      '0123456789abcdef0123456789abcdef': TransferRecord(
        way: TransferWay.tailnet,
        duration: Duration(milliseconds: 1234),
        stages: <TransferStage, Duration>{TransferStage.encrypt: Duration(milliseconds: 200)},
      ),
      'fedcba9876543210fedcba9876543210': TransferRecord(
        way: TransferWay.wifi,
        duration: Duration(milliseconds: 5),
      ),
    };
    final Map<String, Object?> json = <String, Object?>{'transfers': transfersToJson(t)};
    expect(readTransfers(json), t);
    expect(readTransfers(<String, Object?>{}), isEmpty);
    expect(
      () => TransferRecord.fromJson(<String, Object?>{
        'way': 'wifi',
        'ms': 1,
        'stages': <String, Object?>{'gibtsnicht': 1},
      }),
      throwsFormatException,
    );
  });

  test('Zeit je Schritt: summiert, Vorbereiten übernommen, Rest = Netz + Gegenseite', () async {
    final TransferTicket t = monitor.begin(
      itemId: 'item-1',
      direction: TransferDirection.send,
      way: TransferWay.wifi,
      total: 1000,
      stages: const <TransferStage, Duration>{TransferStage.prepare: Duration(seconds: 7)},
    );
    Future<int> work(Duration d) async {
      now = now.add(d);
      return 1;
    }

    expect(await t.time(TransferStage.read, () => work(const Duration(seconds: 1))), 1);
    await t.time(TransferStage.encrypt, () => work(const Duration(seconds: 2)));
    await t.time(TransferStage.read, () => work(const Duration(seconds: 1)));
    now = now.add(const Duration(seconds: 4)); // Netz
    await expectLater(
      t.time(TransferStage.encrypt, () => Future<void>.error(StateError('kaputt'))),
      throwsStateError,
    );
    final TransferRecord r = t.end();
    expect(r.duration, const Duration(seconds: 8));
    expect(r.stages, <TransferStage, Duration>{
      TransferStage.prepare: const Duration(seconds: 7),
      TransferStage.read: const Duration(seconds: 2),
      TransferStage.encrypt: const Duration(seconds: 2),
    });
    expect(otherTime(r), const Duration(seconds: 4));
    expect(stageBreakdown(r).map(((TransferStage?, Duration) e) => e.$1), <TransferStage?>[
      TransferStage.prepare,
      TransferStage.read,
      TransferStage.encrypt,
      null,
    ]);
    expect(
      stageBreakdown(const TransferRecord(way: TransferWay.wifi, duration: Duration(seconds: 1))),
      isEmpty,
    );
  });

  group('aktuelle Geschwindigkeit', () {
    final DateTime t0 = DateTime.utc(2026, 1, 1);
    RateSample at(int ms, int done) => (at: t0.add(Duration(milliseconds: ms)), done: done);

    List<RateSample> feed(List<RateSample> samples) => samples.fold(
      const <RateSample>[],
      (List<RateSample> recent, RateSample s) => pushRateSample(recent, s),
    );

    test('unter der Mindestspanne → keine Zahl', () {
      expect(rateOf(feed(<RateSample>[at(0, 0), at(500, 1000)])), isNull);
    });

    test('nur das Fenster zählt, nicht der Durchschnitt seit Beginn', () {
      final int window = config.liveRateWindow.inMilliseconds;
      // Erst langsam (1 MB/s), dann schnell (10 MB/s): angezeigt wird nur der schnelle Teil.
      final List<RateSample> recent = feed(<RateSample>[
        for (int ms = 0; ms <= 10000; ms += 500) at(ms, ms * 1000),
        for (int ms = 10500; ms <= 10000 + window; ms += 500)
          at(ms, 10000000 + (ms - 10000) * 10000),
      ]);
      expect(rateOf(recent), closeTo(10000000, 1));
    });

    test('Messpunkte dichter als die Anzeige-Taktung werden zusammengefasst', () {
      final List<RateSample> recent = feed(<RateSample>[at(0, 0), at(10, 64), at(20, 128)]);
      expect(recent, hasLength(1));
    });
  });
}
