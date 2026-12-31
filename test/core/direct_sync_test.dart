// WHAT: Direktweg im ganzen Ablauf (PLAN D19, D20; PROTOCOL §6): zwei echte Instanzen mit Sync-Lauf, Direkt-Server und Test-WebDAV.  Geprüft wird, was beim Nutzer ankommt und was der Server sieht.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/sync/progress.dart';

import '../support/raw_http.dart';
import '../support/world.dart';

void main() {
  late TestWorld world;
  late TestDevice mac; // Empfänger.
  late TestDevice phone; // Sender.

  setUp(() async {
    world = await TestWorld.start();
    world.directStall = const Duration(seconds: 1);
    mac = await world.addDevice('Mac', direct: true);
    phone = await world.addDevice('Handy', direct: true);
  });

  Future<void> expectDone(Future<SyncReport> report) async =>
      expect((await report).stop, SyncStop.done);

  /// Ereignisse des Empfängers entstehen im Direkt-Server, nicht in einem eigenen Sync-Lauf.
  Future<void> pump() => Future<void>.delayed(Duration.zero);

  int itemUploads() => world.fake.count('PUT', '/items/');

  HistoryOutcome? outcome(TestDevice device, String id) => device
      .eventsOf<OutboxFinished>()
      .where((OutboxFinished e) => e.itemId == id)
      .map((OutboxFinished e) => e.outcome)
      .firstOrNull;

  group('Empfänger direkt erreichbar', () {
    setUp(() => phone.learn(mac));

    test('Datei kommt an und gilt als zugestellt – WebDAV bleibt unberührt', () async {
      final Uint8List data = randomBytes(3 * testChunkBytes + 17);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac], name: 'Urlaub.jpg');

      await expectDone(phone.sync());
      await pump();
      expect(await mac.received(id), data);
      final ItemReceived received = mac.eventsOf<ItemReceived>().single;
      expect(received.entry.manifest.name, 'Urlaub.jpg');
      expect(received.entry.manifest.sender, phone.id);
      expect(received.entry.status, InboxStatus.acked);
      expect(outcome(phone, id), HistoryOutcome.delivered);
      expect(await phone.store.outbox(), isEmpty);
      expect((await phone.store.history()).single.peers, <String>[mac.id]);
      expect(itemUploads(), 0);
      expect(world.itemExists(id), isFalse);

      // Spätere Läufe ändern nichts: kein zweiter Empfang, keine Bestätigung auf dem Server.
      await expectDone(mac.sync());
      await expectDone(phone.sync());
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));
      expect((await mac.store.history()).single.outcome, HistoryOutcome.received);
      expect(itemUploads(), 0);
    });

    test('Text an das einzige andere Gerät: direkt in die Zwischenablage', () async {
      final String id = await phone.sendText('https://example.org/seite?a=1');
      await expectDone(phone.sync());
      await pump();
      expect(utf8.decode(await mac.received(id)), 'https://example.org/seite?a=1');
      expect(mac.eventsOf<ItemReceived>().single.entry.manifest.clipboard, isTrue);
      expect(itemUploads(), 0);
    });

    test('WebDAV nicht erreichbar: direkt wird trotzdem zugestellt', () async {
      final Uint8List data = randomBytes(2 * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      world.fake.failWhen((String m, String p) => true, status: 0, times: 1000);

      // Der Lauf meldet weiter „Netz fehlt" – der Abruf über WebDAV steht ja noch aus.
      expect((await phone.sync()).stop, SyncStop.network);
      await pump();
      expect(await mac.received(id), data);
      expect(outcome(phone, id), HistoryOutcome.delivered);
      expect(await phone.store.outbox(), isEmpty);

      world.fake.failWhen((String m, String p) => false);
      await expectDone(phone.sync());
      await expectDone(mac.sync());
      expect(itemUploads(), 0);
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));
    });

    test('ein Empfänger direkt, einer nicht: der zweite bekommt es über WebDAV', () async {
      final TestDevice tablet = await world.addDevice('Tablet');
      // Mehr als ein Empfänger zählt wie „an alle" (D11) → automatisch nur im Vordergrund.
      mac.direct.conditions = (foreground: true, askAbove: null, friendMaxBytes: 1 << 40);
      final Uint8List data = randomBytes(2 * testChunkBytes + 5);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac, tablet]);

      await expectDone(phone.sync());
      await pump();
      expect(await mac.received(id), data);
      // Die direkt erhaltene Bestätigung des Mac liegt jetzt auch auf dem Server.
      expect(world.itemFiles(id), containsAll(<String>['ack-${mac.id}.bin', 'manifest.bin']));
      expect(outcome(phone, id), isNull);

      // Der Mac sieht sein Element auf dem Server und lädt nichts erneut.
      final int getsBefore = world.fake.count('GET', 'chunk-');
      await expectDone(mac.sync());
      expect(world.fake.count('GET', 'chunk-'), getsBefore);
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));

      await expectDone(tablet.sync(foreground: true));
      expect(await tablet.received(id), data);
      await expectDone(phone.sync());
      expect(outcome(phone, id), HistoryOutcome.delivered);
      expect(world.itemExists(id), isFalse);
    });

    test('Verlauf hält Weg und Dauer je Gegenstelle fest (direkt = WLAN, sonst WebDAV)', () async {
      final TestDevice tablet = await world.addDevice('Tablet');
      mac.direct.conditions = (foreground: true, askAbove: null, friendMaxBytes: 1 << 40);
      final Uint8List data = randomBytes(2 * testChunkBytes + 5);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac, tablet]);

      await expectDone(phone.sync());
      await pump();
      await expectDone(tablet.sync(foreground: true));
      await expectDone(phone.sync());

      Future<Map<String, TransferRecord>> transfers(TestDevice d) async =>
          (await d.store.history()).singleWhere((HistoryEntry e) => e.itemId == id).transfers;
      final Map<String, TransferRecord> sent = await transfers(phone);
      expect(sent[mac.id]?.way, TransferWay.wifi);
      expect(sent[tablet.id]?.way, TransferWay.webdav);
      expect((await transfers(mac))[phone.id]?.way, TransferWay.wifi);
      expect((await transfers(tablet))[phone.id]?.way, TransferWay.webdav);
      // Jede Seite misst ihre eigenen Schritte, auf beiden Wegen.
      const Set<TransferStage> sender = <TransferStage>{
        TransferStage.prepare,
        TransferStage.read,
        TransferStage.encrypt,
      };
      const Set<TransferStage> receiver = <TransferStage>{
        TransferStage.decrypt,
        TransferStage.write,
        TransferStage.save,
        TransferStage.verify,
      };
      expect(sent[mac.id]!.stages.keys.toSet(), sender);
      expect(sent[tablet.id]!.stages.keys.toSet(), sender);
      expect((await transfers(mac))[phone.id]!.stages.keys.toSet(), receiver);
      expect((await transfers(tablet))[phone.id]!.stages.keys.toSet(), receiver);
      // Nach dem Ende läuft nichts mehr (keine hängende Anzeige).
      for (final TestDevice d in <TestDevice>[phone, mac, tablet]) {
        expect(d.engine.transfers.live, isEmpty);
      }
    });

    test('„an alle" im Hintergrund: Empfänger lehnt direkt ab → Angebot über WebDAV', () async {
      // Erst ab drei Geräten ist „an alle" nicht dasselbe wie „gezielt an eines" (D11).
      await world.addDevice('Tablet');
      final String id = await phone.sendFile(<int>[1, 2, 3], to: null);

      await expectDone(phone.sync());
      await pump();
      expect(mac.eventsOf<ItemReceived>(), isEmpty);
      expect(await mac.store.inbox(), isEmpty);
      expect(world.itemFiles(id), contains('manifest.bin'));

      await expectDone(mac.sync());
      expect(mac.eventsOf<ItemOffered>().single.entry.itemId, id);
      await expectDone(mac.sync(foreground: true));
      expect(await mac.received(id), <int>[1, 2, 3]);
    });

    test('„an alle", Empfänger im Vordergrund: direkt angenommen', () async {
      await world.addDevice('Tablet');
      mac.direct.conditions = (foreground: true, askAbove: null, friendMaxBytes: 1 << 40);
      final String id = await phone.sendFile(<int>[1, 2, 3], to: null);
      await expectDone(phone.sync());
      await pump();
      expect(await mac.received(id), <int>[1, 2, 3]);
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));
    });

    test('Empfänger inzwischen aus: derselbe Lauf weicht auf WebDAV aus', () async {
      await mac.stopServer();
      final Uint8List data = randomBytes(testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      await expectDone(phone.sync());
      expect(world.itemFiles(id), contains('manifest.bin'));
      await expectDone(mac.sync());
      expect(await mac.received(id), data);
      await expectDone(phone.sync());
      expect(outcome(phone, id), HistoryOutcome.delivered);
    });
  });

  group('Abbruch und Weiterlauf über WebDAV', () {
    late CuttingProxy proxy;

    setUp(() async {
      proxy = await CuttingProxy.start(mac.port);
      addTearDown(proxy.close);
      // WHY Handy ohne eigenen Empfang: sonst prüft der Mac nach dem `hello` gegen, und seine
      // Antwort nennt dem Handy den echten Port – das Handy ginge am Zwischenstück vorbei.
      await phone.stopServer();
      // Das Handy erreicht den Mac nur über das Zwischenstück.
      await phone.learn(mac, port: proxy.port);
    });

    test('zu groß für WebDAV: Verbindung reißt ab → nichts auf WebDAV, wartet auf WLAN', () async {
      const int chunks = 8;
      final Uint8List data = randomBytes(chunks * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.cutAfter(4 * testChunkBytes);
      // Grenze unter der Dateigröße (wie 2 GB bei 1 GB Grenze).
      const int webdavMax = 2 * testChunkBytes;

      await expectDone(phone.sync(webdavMax: webdavMax));
      expect(proxy.wasCut, isTrue);
      expect(itemUploads(), 0);
      expect(world.itemExists(id), isFalse);
      expect((await phone.store.outboxEntry(id))!.state!.committed, isFalse);
      // Auch spätere Läufe ohne direkten Weg laden nichts hoch.
      await expectDone(phone.sync(webdavMax: webdavMax));
      expect(itemUploads(), 0);
    });

    test('kurzer Abriss → neue Runde direkt, setzt beim letzten Chunk fort, kein WebDAV', () async {
      const int chunks = 8;
      final Uint8List data = randomBytes(chunks * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.cutAfter(4 * testChunkBytes, once: true);

      await expectDone(phone.sync());
      expect(proxy.wasCut, isTrue);
      expect(itemUploads(), 0);
      expect(await mac.received(id), data);
      expect(outcome(phone, id), HistoryOutcome.delivered);
    });

    test('stummer Abriss → nach der Stillstand-Grenze neue Runde direkt, kein WebDAV', () async {
      const int chunks = 4;
      final Uint8List data = randomBytes(chunks * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.swallowAt('/chunk-00001 ');

      // WHY Frist: ohne Stillstand-Grenze hinge der Lauf, bis die Testzeit abläuft.
      await expectDone(phone.sync().timeout(world.directStall * 5));
      expect(itemUploads(), 0);
      expect(await mac.received(id), data);
      expect(outcome(phone, id), HistoryOutcome.delivered);
    });

    test('Verbindung reißt mitten in der Datei → Rest kommt über WebDAV, nichts doppelt', () async {
      const int chunks = 8;
      final Uint8List data = randomBytes(chunks * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.cutAfter(4 * testChunkBytes);

      // Sender: Direktweg scheitert → im selben Lauf vollständig auf WebDAV.
      await expectDone(phone.sync());
      expect(proxy.wasCut, isTrue);
      expect(world.itemFiles(id), contains('manifest.bin'));
      expect(mac.eventsOf<ItemReceived>(), isEmpty);

      // Empfänger: behält die direkt erhaltenen Chunks und lädt nur die fehlenden.
      final Set<int> kept = (await mac.store.inboxEntry(id))!.doneChunks;
      expect(kept, isNotEmpty);
      expect(kept.length, lessThan(chunks));
      await expectDone(mac.sync());
      expect(world.fake.count('GET', 'chunk-'), chunks - kept.length);
      expect(await mac.received(id), data);
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));

      await expectDone(phone.sync());
      expect(outcome(phone, id), HistoryOutcome.delivered);
      expect(world.itemExists(id), isFalse);
      // Der Verlauf nennt, wo der Direktweg abbrach (Fehlersuche).
      final WayFailure failure = (await phone.store.history())
          .singleWhere((HistoryEntry e) => e.itemId == id)
          .wayFailures
          .single;
      expect((failure.deviceId, failure.way), (mac.id, TransferWay.wifi));
      expect(failure.fault.step, DirectStep.chunk);
      expect(failure.fault.chunk, lessThan(chunks));
      expect(failure.fault.problem, DirectProblem.connection);
    });

    test('Abbruch schon beim Manifest → alles über WebDAV', () async {
      final Uint8List data = randomBytes(3 * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.cutAfter(0);

      await expectDone(phone.sync());
      expect(await mac.store.inbox(), isEmpty);
      await expectDone(mac.sync());
      expect(world.fake.count('GET', 'chunk-'), 3);
      expect(await mac.received(id), data);
    });

    test('Antwort auf `commit` geht verloren → Empfänger bestätigt über WebDAV nach', () async {
      final Uint8List data = randomBytes(2 * testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.dropCommitReply = true;

      // Der Mac hat alles; das Handy weiß es nicht und lädt hoch.
      await expectDone(phone.sync());
      await pump();
      expect(proxy.wasCut, isTrue);
      expect(await mac.received(id), data);
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));
      expect(outcome(phone, id), isNull);
      expect(world.itemFiles(id), isNot(contains('ack-${mac.id}.bin')));

      // Der Mac sieht sein Element ohne eigene Bestätigung → legt sie hin, lädt nichts.
      await expectDone(mac.sync());
      expect(world.fake.count('GET', 'chunk-'), 0);
      expect(world.itemFiles(id), contains('ack-${mac.id}.bin'));
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));

      await expectDone(phone.sync());
      expect(outcome(phone, id), HistoryOutcome.delivered);
      expect(world.itemExists(id), isFalse);
    });

    test('gespeichert und danach erneut auf dem Server gesehen: kein zweiter Empfang', () async {
      final Uint8List data = randomBytes(testChunkBytes);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      proxy.dropCommitReply = true;
      await expectDone(phone.sync());
      await pump();
      // Die Plattform hat gespeichert und den Eingang geleert.
      await mac.engine.consume(id);

      await expectDone(mac.sync());
      expect(world.fake.count('GET', 'chunk-'), 0);
      expect(world.itemFiles(id), contains('ack-${mac.id}.bin'));
      expect(mac.eventsOf<ItemReceived>(), hasLength(1));
      await expectDone(phone.sync());
      expect(outcome(phone, id), HistoryOutcome.delivered);
    });
  });

  group('Empfänger nicht direkt erreichbar', () {
    test('keine bekannte Adresse → wie bisher über WebDAV, ohne Verbindungsversuch', () async {
      final Uint8List data = randomBytes(testChunkBytes + 1);
      final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
      await expectDone(phone.sync());
      expect(world.itemFiles(id), contains('manifest.bin'));
      expect(phone.direct.reachability.checks(mac.id), isEmpty);
      await expectDone(mac.sync());
      expect(await mac.received(id), data);
    });

    test('Prüfung älter als 2 min → kein Direktversuch auf Verdacht', () async {
      await phone.learn(mac);
      world.advance(const Duration(minutes: 3));
      final String id = await phone.sendFile(<int>[1, 2], to: <TestDevice>[mac]);
      await expectDone(phone.sync());
      await pump();
      expect(world.itemFiles(id), contains('manifest.bin'));
      expect(mac.eventsOf<ItemReceived>(), isEmpty);
    });
  });
}
