// WHAT: Was die Liste „Aktivität" zeigt: Phase, Balken, Weg; Stapel als ein Eintrag (PLAN D30).

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/activity.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/progress.dart';

const String me = '11111111111111111111111111111111';
const String mac = '22222222222222222222222222222222';
const String a = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String b = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const String c = 'cccccccccccccccccccccccccccccccc';
const String d = 'dddddddddddddddddddddddddddddddd';
const String e = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
final DateTime t0 = DateTime.utc(2026, 12, 5, 12);

Manifest manifest(String id, {String? batchId, String sender = me, int size = 100}) => Manifest(
  itemId: id,
  sender: sender,
  recipients: <String>[if (sender == me) mac else me],
  createdAt: t0,
  kind: ItemKind.file,
  clipboard: false,
  ttlSec: null,
  batchId: batchId,
  name: '$id.bin',
  mime: 'application/octet-stream',
  size: size,
  sha256: Uint8List(32),
  chunkSize: config.chunkBytes,
  chunkCount: Manifest.chunkCountFor(size, config.chunkBytes),
  dek: Uint8List(32),
);

OutboxEntry outbox(
  String id, {
  String? batchId,
  bool prepared = true,
  bool committed = false,
  Map<String, DateTime> delivered = const <String, DateTime>{},
}) => OutboxEntry(
  meta: OutboxMeta(
    id: id,
    kind: ItemKind.file,
    clipboard: false,
    name: '$id.bin',
    mime: 'application/octet-stream',
    batchId: batchId,
    createdAt: t0,
    target: const SendToAll(),
    largeApproved: false,
    cancelled: false,
  ),
  state: prepared
      ? OutboxState(
          manifest: manifest(id, batchId: batchId),
          committed: committed,
          delivered: delivered,
          declined: const <String>{},
          transfers: const <String, TransferRecord>{},
          prepareTime: null,
          wayFailures: const <WayFailure>[],
        )
      : null,
);

InboxEntry inbox(String id, InboxStatus status, {Set<int> done = const <int>{}}) => InboxEntry(
  manifest: manifest(id, sender: mac),
  status: status,
  userRequested: false,
  doneChunks: done,
  receivedAt: null,
  directAt: null,
  transfer: null,
  friendId: null,
);

LiveTransfer live(
  String id,
  TransferDirection direction, {
  int done = 50,
  List<RateSample> recent = const <RateSample>[],
}) => LiveTransfer(
  itemId: id,
  direction: direction,
  way: TransferWay.tailnet,
  done: done,
  total: 100,
  startedAt: t0,
  recent: recent,
);

ActivityItem single(List<ActivityRow> rows) => (rows.single as SingleRow).item;

List<ActivityRow> build({
  required List<InboxEntry> inbox,
  required List<OutboxEntry> outbox,
  required Map<String, LiveTransfer> live,
  Map<String, HeldWay> held = const <String, HeldWay>{},
  int? askAbove,
  int webdavMax = 1000,
}) => activityRows(
  inbox: inbox,
  outbox: outbox,
  live: live,
  held: held,
  askAbove: askAbove,
  webdavMax: webdavMax,
);

void main() {
  group('Ausgang', () {
    final List<(String, OutboxEntry, ActivityPhase)> table = <(String, OutboxEntry, ActivityPhase)>[
      ('nicht vorbereitet', outbox(a, prepared: false), ActivityPhase.preparing),
      ('vorbereitet, nichts läuft', outbox(a), ActivityPhase.queued),
      ('auf dem Server', outbox(a, committed: true), ActivityPhase.waitingForPickup),
      (
        'alle haben bestätigt',
        outbox(a, delivered: <String, DateTime>{mac: t0}),
        ActivityPhase.delivered,
      ),
    ];
    for (final (String name, OutboxEntry entry, ActivityPhase phase) in table) {
      test(name, () {
        final ActivityItem item = single(
          build(
            inbox: const <InboxEntry>[],
            outbox: <OutboxEntry>[entry],
            live: const <String, LiveTransfer>{},
          ),
        );
        expect(item.phase, phase);
      });
    }

    test('läuft: Balken und Weg aus dem Fortschritt', () {
      final ActivityItem item = single(
        build(
          inbox: const <InboxEntry>[],
          outbox: <OutboxEntry>[outbox(a)],
          live: <String, LiveTransfer>{a: live(a, TransferDirection.send)},
        ),
      );
      expect(item.phase, ActivityPhase.sending);
      expect(item.fraction, 0.5);
      expect(item.way, TransferWay.tailnet);
    });

    test('läuft: aktuelle Geschwindigkeit aus den letzten Messpunkten', () {
      final ActivityItem item = single(
        build(
          inbox: const <InboxEntry>[],
          outbox: <OutboxEntry>[outbox(a)],
          live: <String, LiveTransfer>{
            a: live(
              a,
              TransferDirection.send,
              recent: <RateSample>[
                (at: t0, done: 0),
                (at: t0.add(const Duration(seconds: 2)), done: 4000000),
              ],
            ),
          },
        ),
      );
      expect(item.rate, 2000000);
    });

    test('größer als die WebDAV-Grenze → wartet auf direkten Weg (D8)', () {
      ActivityPhase phase(int webdavMax) => single(
        build(
          inbox: const <InboxEntry>[],
          outbox: <OutboxEntry>[outbox(a)],
          live: const <String, LiveTransfer>{},
          webdavMax: webdavMax,
        ),
      ).phase;
      expect(phase(99), ActivityPhase.directOnly);
      expect(phase(100), ActivityPhase.queued);
    });
  });

  test('wartet auf „trotzdem senden": Phase, Weg für den Knopf, Größe (D9)', () {
    final ActivityItem item = single(
      build(
        inbox: const <InboxEntry>[],
        outbox: <OutboxEntry>[outbox(a)],
        live: const <String, LiveTransfer>{},
        held: const <String, HeldWay>{a: HeldWay.webdav},
      ),
    );
    expect(item.phase, ActivityPhase.held);
    expect(item.heldWay, HeldWay.webdav);
    expect(item.size, 100);
  });

  group('Eingang', () {
    test('angeboten über der Grenze: groß markiert (D9)', () {
      final ActivityItem item = single(
        build(
          inbox: <InboxEntry>[inbox(a, InboxStatus.offered)],
          outbox: const <OutboxEntry>[],
          live: const <String, LiveTransfer>{},
          askAbove: 50,
        ),
      );
      expect(item.large, isTrue);
    });

    test('angeboten', () {
      final ActivityItem item = single(
        build(
          inbox: <InboxEntry>[inbox(a, InboxStatus.offered)],
          outbox: const <OutboxEntry>[],
          live: const <String, LiveTransfer>{},
        ),
      );
      expect(item.phase, ActivityPhase.offered);
      expect(item.fraction, isNull);
    });

    test('unterbrochen: Balken aus den gespeicherten Chunks', () {
      final ActivityItem item = single(
        build(
          inbox: <InboxEntry>[
            inbox(a, InboxStatus.downloading, done: <int>{0}),
          ],
          outbox: const <OutboxEntry>[],
          live: const <String, LiveTransfer>{},
        ),
      );
      expect(item.phase, ActivityPhase.paused);
      expect(item.fraction, 1); // Ein Chunk = alles.
    });

    test('läuft', () {
      final ActivityItem item = single(
        build(
          inbox: <InboxEntry>[inbox(a, InboxStatus.downloading)],
          outbox: const <OutboxEntry>[],
          live: <String, LiveTransfer>{a: live(a, TransferDirection.receive, done: 25)},
        ),
      );
      expect(item.phase, ActivityPhase.receiving);
      expect(item.fraction, 0.25);
    });
  });

  test('Stapel: ein Eintrag; Fortschritt = Mittel, fertige zählen voll', () {
    const String batch = 'cccccccccccccccccccccccccccccccc';
    final List<ActivityRow> rows = build(
      inbox: const <InboxEntry>[],
      outbox: <OutboxEntry>[
        outbox(a, batchId: batch, committed: true),
        outbox(b, batchId: batch),
      ],
      live: <String, LiveTransfer>{b: live(b, TransferDirection.send)},
    );
    final BatchRow row = rows.single as BatchRow;
    expect(row.items, hasLength(2));
    expect(row.fraction, 0.75);
    expect(row.way, TransferWay.tailnet);
  });

  test('Stapel mit nur noch einem Element: normaler Eintrag', () {
    final List<ActivityRow> rows = build(
      inbox: const <InboxEntry>[],
      outbox: <OutboxEntry>[outbox(a, batchId: 'cccccccccccccccccccccccccccccccc')],
      live: const <String, LiveTransfer>{},
    );
    expect(rows.single, isA<SingleRow>());
  });

  test('Abbrechen: Absage verschwindet, Abbruch zeigt „wird abgebrochen"; „X" nur, solange '
      'etwas abzubrechen ist', () {
    final OutboxEntry sending = outbox(a);
    final OutboxEntry cancelled = OutboxEntry(
      meta: outbox(b).meta.withCancelled(),
      state: outbox(b).state,
    );
    final List<ActivityRow> rows = build(
      inbox: <InboxEntry>[inbox(c, InboxStatus.declined), inbox(d, InboxStatus.downloading)],
      outbox: <OutboxEntry>[sending, cancelled],
      live: const <String, LiveTransfer>{},
    );
    final List<ActivityItem> items = rows.map((ActivityRow r) => (r as SingleRow).item).toList();
    expect(items.map((ActivityItem i) => i.itemId), <String>[d, a, b]);
    expect(items.map((ActivityItem i) => i.cancellable), <bool>[true, true, false]);
    expect(items.last.phase, ActivityPhase.cancelling);
    // Vollständig empfangen bzw. überall angekommen → nichts mehr abzubrechen.
    expect(
      single(
        build(
          inbox: <InboxEntry>[inbox(e, InboxStatus.received)],
          outbox: const <OutboxEntry>[],
          live: const <String, LiveTransfer>{},
        ),
      ).cancellable,
      isFalse,
    );
  });
}
