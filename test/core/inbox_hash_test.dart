// WHAT: Prüfsumme beim Empfang: läuft Chunk für Chunk mit; nach Lücke, anderer Reihenfolge oder Neustart über die ganze Datei.  Jeder Weg muss dasselbe Ergebnis liefern.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/inbox.dart';
import 'package:simpleshare/core/sync/progress.dart';

import '../support/world.dart';

void main() {
  late TestWorld world;
  late TestDevice mac;
  late TestDevice phone;

  setUp(() async {
    world = await TestWorld.start();
    mac = await world.addDevice('Mac');
    phone = await world.addDevice('Handy');
  });

  Future<void> add(Inbox inbox, TestItem item, Iterable<int> order) async {
    for (final int i in order) {
      expect(
        await inbox.addChunk(item.id, i, item.chunks[i], direct: false, time: untimed),
        ChunkResult.stored,
      );
    }
  }

  Future<TestItem> opened(Uint8List data) async {
    final TestItem item = await TestItem.build(phone, <TestDevice>[mac], data);
    await mac.engine.inbox.open(item.manifest, direct: false);
    return item;
  }

  final Uint8List data = randomBytes(5 * testChunkBytes + 300);

  test('der Reihe nach → empfangen, Daten stimmen', () async {
    final TestItem item = await opened(data);
    await add(mac.engine.inbox, item, <int>[0, 1, 2, 3, 4, 5]);
    expect(await mac.engine.inbox.finish(item.id, ticket: null), FinishResult.received);
    expect(await mac.received(item.id), data);
  });

  test('andere Reihenfolge und doppelte Chunks → über die Datei, empfangen', () async {
    final TestItem item = await opened(data);
    await add(mac.engine.inbox, item, <int>[0, 1, 1, 3, 2, 5, 4]);
    expect(await mac.engine.inbox.finish(item.id, ticket: null), FinishResult.received);
    expect(await mac.received(item.id), data);
  });

  test('Neustart mitten im Empfang → über die Datei, empfangen', () async {
    final TestItem item = await opened(data);
    await add(mac.engine.inbox, item, <int>[0, 1, 2]);
    final Inbox restarted = Inbox(
      identity: mac.identity,
      store: mac.store,
      clock: world.clock,
      emit: (_) {},
    );
    await add(restarted, item, <int>[3, 4, 5]);
    expect(await restarted.finish(item.id, ticket: null), FinishResult.received);
  });

  test('Prüfsumme im Manifest passt nicht zum Inhalt → verworfen (laufende Summe)', () async {
    final TestItem item = await TestItem.build(phone, <TestDevice>[mac], data);
    final Manifest m = item.manifest;
    // Gleiche Chunks (gleicher Schlüssel, gleiche ID), nur die Prüfsumme ist eine andere.
    final Manifest wrong = Manifest(
      itemId: m.itemId,
      sender: m.sender,
      recipients: m.recipients,
      createdAt: m.createdAt,
      kind: m.kind,
      clipboard: m.clipboard,
      ttlSec: m.ttlSec,
      batchId: m.batchId,
      name: m.name,
      mime: m.mime,
      size: m.size,
      sha256: Uint8List.fromList(m.sha256)..[0] ^= 1,
      chunkSize: m.chunkSize,
      chunkCount: m.chunkCount,
      dek: m.dek,
    );
    await mac.engine.inbox.open(wrong, direct: false);
    await add(mac.engine.inbox, item, <int>[0, 1, 2, 3, 4, 5]);
    expect(await mac.engine.inbox.finish(item.id, ticket: null), FinishResult.rejected);
    expect(await mac.store.inboxEntry(item.id), isNull);
    expect((await mac.store.history()).single.outcome, HistoryOutcome.failed);
  });
}
