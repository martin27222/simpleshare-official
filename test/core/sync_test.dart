// WHAT: Sync Ende-zu-Ende: echte Engines, echter Speicher, echtes WebDAV-Protokoll (Test-Server).
// WHY: belegt die Abläufe aus PLAN §5 inkl. Abbruch, Fortsetzen, Angriffen und Aufräumen – nicht nur die Entscheidungen (die prüft `decide_test.dart`).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart' as hash;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/enqueue.dart';
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/webdav/client.dart';

import '../support/harness.dart';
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

  Future<void> expectDone(Future<SyncReport> report) async =>
      expect((await report).stop, SyncStop.done);

  group('Datei gezielt senden (PLAN §5.3, §5.5)', () {
    test('senden → empfangen → bestätigen → „zugestellt" → Server leer', () async {
      final Uint8List data = randomBytes(3 * testChunkBytes + 17);
      final String id = await mac.sendFile(data, to: <TestDevice>[phone], name: 'Urlaub.jpg');

      await expectDone(mac.sync());
      expect(world.itemFiles(id), <String>[
        'chunk-00000.bin',
        'chunk-00001.bin',
        'chunk-00002.bin',
        'chunk-00003.bin',
        'manifest.bin',
      ]);
      // Quelldatei wird nach dem Hochladen nicht mehr gebraucht.
      expect(await mac.store.outboxPayload(id).exists(), isFalse);
      expect(mac.eventsOf<OutboxFinished>(), isEmpty);

      // Handy im Hintergrund: gezielt gesendet → automatisch.
      await expectDone(phone.sync());
      expect(await phone.received(id), data);
      final ItemReceived received = phone.eventsOf<ItemReceived>().single;
      expect(received.entry.manifest.name, 'Urlaub.jpg');
      expect(received.entry.manifest.sender, mac.id);
      expect(received.entry.status, InboxStatus.acked);
      // Einziger Empfänger hat bestätigt → Daten sofort weg, Manifest + Bestätigung bleiben.
      expect(world.itemFiles(id), <String>['ack-${phone.id}.bin', 'manifest.bin']);

      await expectDone(mac.sync());
      expect(mac.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.delivered);
      expect(world.itemExists(id), isFalse);
      expect(await mac.store.outbox(), isEmpty);

      final HistoryEntry sent = (await mac.store.history()).single;
      expect(sent.outcome, HistoryOutcome.delivered);
      expect(sent.peers, <String>[phone.id]);
      expect(sent.name, 'Urlaub.jpg');
      final HistoryEntry got = (await phone.store.history()).single;
      expect(got.direction, HistoryDirection.received);
      expect(got.peers, <String>[mac.id]);

      // Plattform hat gespeichert → lokale Kopie weg; weitere Läufe tun nichts mehr.
      await phone.engine.consume(id);
      expect(await phone.store.inbox(), isEmpty);
      expect((await phone.sync()).actions, 2);
      expect((await mac.sync()).actions, 2);
    });

    test('zu groß: Verlauf nennt den Grund, nichts geht auf den Server (D8)', () async {
      final String id = await mac.sendFile(<int>[1], to: <TestDevice>[phone]);
      final RandomAccessFile raf = await mac.store.outboxPayload(id).open(mode: FileMode.append);
      await raf.setPosition(config.maxItemBytes);
      await raf.writeByte(0);
      await raf.close();

      await expectDone(mac.sync());
      final HistoryEntry entry = (await mac.store.history()).single;
      expect((entry.outcome, entry.failure), (HistoryOutcome.failed, FailureReason.tooLarge));
      expect(world.itemExists(id), isFalse);
      expect(await mac.store.outbox(), isEmpty);
    });

    test('Server sieht weder Inhalt noch Namen', () async {
      final List<int> data = utf8.encode('streng geheimer Inhalt ' * 20);
      final String id = await mac.sendFile(data, to: <TestDevice>[phone], name: 'Geheim.txt');
      await mac.sync();
      final String visible = latin1.decode(<int>[
        for (final String path in world.fake.pathsUnder(ServerPaths.itemDir(id)))
          ...?world.fake.file(path),
      ]);
      expect(visible.contains('geheimer'), isFalse);
      expect(visible.contains('Geheim.txt'), isFalse);
      expect(visible.contains(mac.id), isFalse);
    });

    test('Größen: leer, genau ein Chunk, genau zwei Chunks', () async {
      for (final int size in <int>[0, testChunkBytes, 2 * testChunkBytes]) {
        final Uint8List data = randomBytes(size);
        final String id = await mac.sendFile(data, to: <TestDevice>[phone]);
        await mac.sync();
        await phone.sync();
        expect(await phone.received(id), data, reason: 'Größe $size');
      }
      await mac.sync();
      expect(mac.eventsOf<OutboxFinished>().length, 3);
    });

    test('mehrere Dateien: je Datei ein Element mit gemeinsamer batchId (D30)', () async {
      final String batch = randomId();
      final String a = await mac.sendFile(<int>[1], to: <TestDevice>[phone], batchId: batch);
      final String b = await mac.sendFile(<int>[2], to: <TestDevice>[phone], batchId: batch);
      await mac.sync();
      await phone.sync();
      final List<ItemReceived> received = phone.eventsOf<ItemReceived>();
      expect(received.map((ItemReceived e) => e.entry.itemId).toSet(), <String>{a, b});
      expect(received.map((ItemReceived e) => e.entry.manifest.batchId).toSet(), <String>{batch});
    });

    test('Empfänger erst später gewählt: vorher passiert nichts', () async {
      final String id = await enqueueFile(
        mac.store,
        data: Stream<List<int>>.value(<int>[1, 2, 3]),
        name: 'spaeter.bin',
        mime: 'application/octet-stream',
        clock: world.clock,
      );
      await mac.sync();
      expect(world.itemExists(id), isFalse);
      await chooseTarget(mac.store, id, SendToDevices(<String>[phone.id]));
      await mac.sync();
      expect(world.itemExists(id), isTrue);
    });
  });

  group('An alle und Zwischenablage (D6, D11, D12, D29)', () {
    late TestDevice tablet;

    setUp(() async => tablet = await world.addDevice('Tablet'));

    test('Datei an alle: im Hintergrund nur anbieten, nach „Herunterladen" laden', () async {
      final Uint8List data = randomBytes(100);
      final String id = await mac.sendFile(data, to: null);
      await mac.sync();

      await expectDone(phone.sync());
      expect(phone.eventsOf<ItemOffered>().single.entry.itemId, id);
      expect(phone.eventsOf<ItemReceived>(), isEmpty);
      // Kein zweites Angebot beim nächsten Abruf.
      await phone.sync();
      expect(phone.eventsOf<ItemOffered>().length, 1);

      await phone.engine.requestDownload(id);
      await phone.sync();
      expect(await phone.received(id), data);

      // Tablet im Vordergrund: lädt sofort.  Danach haben alle bestätigt → Daten weg.
      await tablet.sync(foreground: true);
      expect(await tablet.received(id), data);
      expect(world.itemFiles(id).where((String f) => f.startsWith('chunk-')), isEmpty);

      await mac.sync();
      expect(mac.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.delivered);
      expect(world.itemExists(id), isFalse);
    });

    test('Text an alle: kommt als Zwischenablage-Element auch im Hintergrund an', () async {
      final String id = await mac.sendText('Hallo vom Mac');
      await mac.sync();
      await phone.sync();
      final ItemReceived received = phone.eventsOf<ItemReceived>().single;
      expect(utf8.decode(await phone.received(id)), 'Hallo vom Mac');
      expect(received.entry.manifest.clipboard, isTrue);
      expect(received.entry.manifest.kind, ItemKind.text);
      expect(received.entry.manifest.ttlSec, config.clipboardTtlDefaultSeconds);
      expect(received.entry.manifest.recipients.toSet(), <String>{phone.id, tablet.id});
      // Datei an dieselben Empfänger: Frist für Dateien (D29).
      final String fileId = await mac.sendFile(<int>[1, 2, 3], to: null);
      await mac.sync();
      expect(
        (await mac.store.outboxEntry(fileId))!.state!.manifest.ttlSec,
        testTtls.item.inSeconds,
      );
      // Verlauf: bei Zwischenablage kein Inhalt und kein Name.
      expect((await phone.store.history()).single.name, isNull);
    });

    test('Zwischenablage, niemand holt ab → Lauf zum Fristende, danach verfallen', () async {
      final String id = await mac.sendText('geheim');
      final SyncReport first = await mac.sync();
      final DateTime createdAt = (await mac.store.outboxEntry(id))!.meta.createdAt;
      expect(
        first.nextExpiry,
        createdAt.add(const Duration(seconds: config.clipboardTtlDefaultSeconds)),
      );

      world.advance(const Duration(seconds: config.clipboardTtlDefaultSeconds + 1));
      final SyncReport second = await mac.sync();
      expect(mac.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.expired);
      expect(await mac.store.outboxEntry(id), isNull);
      expect((await mac.store.history()).single.clipboard, isTrue);
      expect(second.nextExpiry, isNull);
    });

    test('Link wird als Link erkannt', () async {
      await mac.sendText(' https://example.org/seite?a=1 ');
      await mac.sync();
      await phone.sync();
      expect(phone.eventsOf<ItemReceived>().single.entry.manifest.kind, ItemKind.link);
    });

    test('Zwischenablage: nach 2 min löscht der Sender; spätes Gerät bekommt nichts', () async {
      final String id = await mac.sendText('nur kurz gültig');
      await mac.sync();
      await phone.sync();
      await mac.sync();
      // Tablet hat noch nicht bestätigt → noch nicht abgeschlossen.
      expect(mac.eventsOf<OutboxFinished>(), isEmpty);
      expect(world.itemExists(id), isTrue);

      world.advance(const Duration(minutes: 2, seconds: 5));
      await mac.sync();
      expect(mac.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.expired);
      expect(world.itemExists(id), isFalse);

      await tablet.sync(foreground: true);
      expect(tablet.eventsOf<ItemReceived>(), isEmpty);
      expect(await tablet.store.inbox(), isEmpty);
    });

    test('Zwischenablage: ist der Sender weg, löscht ein beliebiges Gerät nach 2 min', () async {
      final String id = await mac.sendText('x');
      await mac.sync();
      world.advance(const Duration(minutes: 3));
      await tablet.sync(foreground: true);
      expect(tablet.eventsOf<ItemReceived>(), isEmpty);
      expect(world.itemExists(id), isFalse);
    });

    test('ohne andere Geräte lässt sich nichts „an alle" senden', () async {
      final TestWorld solo = await TestWorld.start();
      final TestDevice only = await solo.addDevice('Allein');
      await only.sendText('niemand da');
      await only.sync();
      expect(only.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.failed);
      expect(await only.store.outbox(), isEmpty);
    });
  });

  group('Abbruch und Fortsetzen (D8)', () {
    test('Upload bricht ab → nächster Lauf lädt nur die fehlenden Chunks hoch', () async {
      final Uint8List data = randomBytes(5 * testChunkBytes + 100);
      final String id = await mac.sendFile(data, to: <TestDevice>[phone]);
      world.fake.failWhen(
        (String m, String p) => m == 'PUT' && p.endsWith('chunk-00003.bin'),
        status: 0,
      );

      expect((await mac.sync()).stop, SyncStop.network);
      expect(world.itemFiles(id), <String>[
        'chunk-00000.bin',
        'chunk-00001.bin',
        'chunk-00002.bin',
      ]);

      // Empfänger sieht das halbe Element, lädt aber nichts (kein Manifest = kein Commit).
      await phone.sync();
      expect(await phone.store.inbox(), isEmpty);

      final int putsBefore = world.fake.count('PUT', 'chunk-');
      await expectDone(mac.sync());
      expect(world.fake.count('PUT', 'chunk-') - putsBefore, 3);
      await phone.sync();
      expect(await phone.received(id), data);
    });

    test('unvollständig gespeicherter Chunk (falsche Größe) wird neu hochgeladen', () async {
      final Uint8List data = randomBytes(2 * testChunkBytes);
      final String id = await mac.sendFile(data, to: <TestDevice>[phone]);
      world.fake.failWhen(
        (String m, String p) => m == 'PUT' && p.endsWith('chunk-00001.bin'),
        status: 0,
      );
      await mac.sync();
      world.fake.plant(ServerPaths.chunkFile(id, 0), <int>[1, 2, 3]);
      await expectDone(mac.sync());
      await phone.sync();
      expect(await phone.received(id), data);
    });

    test('Download bricht ab → nächster Lauf lädt nur die fehlenden Chunks', () async {
      final Uint8List data = randomBytes(4 * testChunkBytes);
      final String id = await mac.sendFile(data, to: <TestDevice>[phone]);
      await mac.sync();
      world.fake.failWhen(
        (String m, String p) => m == 'GET' && p.endsWith('chunk-00002.bin'),
        status: 0,
      );

      expect((await phone.sync()).stop, SyncStop.network);
      final InboxEntry partial = (await phone.store.inboxEntry(id))!;
      expect(partial.status, InboxStatus.downloading);
      expect(partial.doneChunks, <int>{0, 1});
      expect(phone.eventsOf<ItemReceived>(), isEmpty);

      final int getsBefore = world.fake.count('GET', 'chunk-');
      await expectDone(phone.sync());
      expect(world.fake.count('GET', 'chunk-') - getsBefore, 2);
      expect(await phone.received(id), data);
    });

    test('Server-Störung (503) beendet den Lauf; Anmeldefehler ebenso', () async {
      await mac.sendFile(<int>[1], to: <TestDevice>[phone]);
      world.fake.failWhen((String m, String p) => m == 'PUT', status: 503);
      expect((await mac.sync()).stop, SyncStop.server);
      world.fake.failWhen((String m, String p) => true, status: 401);
      expect((await mac.sync()).stop, SyncStop.auth);
      await expectDone(mac.sync());
    });

    test('zwei Läufe gleichzeitig laufen nacheinander, nicht durcheinander', () async {
      final Uint8List data = randomBytes(3 * testChunkBytes);
      final String id = await mac.sendFile(data, to: <TestDevice>[phone]);
      final List<SyncReport> reports = await Future.wait(<Future<SyncReport>>[
        mac.sync(),
        mac.sync(),
      ]);
      expect(reports.map((SyncReport r) => r.stop), everyElement(SyncStop.done));
      expect(world.fake.count('PUT', 'chunk-'), 3);
      await phone.sync();
      expect(await phone.received(id), data);
    });
  });

  group('Angriffe (D1, PROTOCOL §5 Manifest-Prüfung)', () {
    test('Server verändert einen Chunk → verworfen, nie bestätigt, nie erneut geladen', () async {
      final String id = await mac.sendFile(
        randomBytes(2 * testChunkBytes),
        to: <TestDevice>[phone],
      );
      await mac.sync();
      final Uint8List chunk = world.fake.file(ServerPaths.chunkFile(id, 1))!;
      world.fake.plant(ServerPaths.chunkFile(id, 1), Uint8List.fromList(chunk)..[40] ^= 1);

      await expectDone(phone.sync());
      expect(phone.eventsOf<IncomingRejected>().single.manifest.itemId, id);
      expect(phone.eventsOf<ItemReceived>(), isEmpty);
      expect(await phone.store.inbox(), isEmpty);
      expect(world.itemFiles(id).any((String f) => f.startsWith('ack-')), isFalse);
      expect((await phone.store.history()).single.outcome, HistoryOutcome.failed);

      final int gets = world.fake.count('GET', 'chunk-');
      await phone.sync();
      expect(world.fake.count('GET', 'chunk-'), gets);
    });

    test('Server vertauscht zwei Chunks → verworfen', () async {
      final String id = await mac.sendFile(
        randomBytes(2 * testChunkBytes),
        to: <TestDevice>[phone],
      );
      await mac.sync();
      final Uint8List c0 = world.fake.file(ServerPaths.chunkFile(id, 0))!;
      final Uint8List c1 = world.fake.file(ServerPaths.chunkFile(id, 1))!;
      world.fake.plant(ServerPaths.chunkFile(id, 0), c1);
      world.fake.plant(ServerPaths.chunkFile(id, 1), c0);
      await phone.sync();
      expect(phone.eventsOf<IncomingRejected>().length, 1);
    });

    test(
      'Server schneidet den letzten Chunk ab (legt den vorletzten als letzten hin) → verworfen',
      () async {
        final String id = await mac.sendFile(
          randomBytes(3 * testChunkBytes),
          to: <TestDevice>[phone],
        );
        await mac.sync();
        world.fake.plant(
          ServerPaths.chunkFile(id, 2),
          world.fake.file(ServerPaths.chunkFile(id, 1))!,
        );
        await phone.sync();
        expect(phone.eventsOf<IncomingRejected>().length, 1);
      },
    );

    test('Server liefert übergroßen Chunk → verworfen, ohne ihn ganz zu laden', () async {
      final String id = await mac.sendFile(randomBytes(10), to: <TestDevice>[phone]);
      await mac.sync();
      world.fake.plant(ServerPaths.chunkFile(id, 0), Uint8List(5 * 1024 * 1024));
      await phone.sync();
      expect(phone.eventsOf<IncomingRejected>().length, 1);
    });

    test('Manifest an fremder Stelle (anderes Element) wird nicht angenommen', () async {
      final String id = await mac.sendFile(randomBytes(10), to: <TestDevice>[phone]);
      await mac.sync();
      final String other = randomId();
      for (final String path in world.fake.pathsUnder(ServerPaths.itemDir(id))) {
        world.fake.plant(
          '${ServerPaths.itemDir(other)}/${path.split('/').last}',
          world.fake.file(path)!,
        );
      }
      await phone.sync();
      expect(phone.eventsOf<ItemReceived>().map((ItemReceived e) => e.entry.itemId), <String>[id]);
      expect(await phone.store.inboxEntry(other), isNull);
    });

    test(
      'Server spielt ein altes Element nach 15 Tagen erneut ein → nicht erneut empfangen',
      () async {
        final String id = await mac.sendFile(randomBytes(10), to: <TestDevice>[phone]);
        await mac.sync();
        final Map<String, Uint8List> recorded = <String, Uint8List>{
          for (final String path in world.fake.pathsUnder(ServerPaths.itemDir(id)))
            path: world.fake.file(path)!,
        };
        await phone.sync();
        await mac.sync();
        await phone.engine.consume(id);
        expect(world.itemExists(id), isFalse);

        // „Gesehen" reicht 14 Tage zurück: nach dem nächsten Empfang ist der alte Eintrag weg.
        world.advance(const Duration(days: 15));
        await mac.sendFile(randomBytes(10), to: <TestDevice>[phone]);
        await mac.sync();
        await phone.sync();
        expect(await phone.store.seen(), isNot(contains(id)));

        // Der Server legt die Kopien mit frischem Zeitstempel wieder hin.
        recorded.forEach(world.fake.plant);
        await expectDone(phone.sync(foreground: true));
        expect(phone.eventsOf<ItemReceived>().length, 2);
        expect(await phone.store.inboxEntry(id), isNull);
      },
    );

    test(
      'Gerät mit Gruppenschlüssel, aber ohne Zulassung → erst nach Zulassung angenommen',
      () async {
        final TestDevice newcomer = await world.addDevice('Neu', trusted: false);
        final Uint8List data = randomBytes(50);
        final String id = await newcomer.sendFile(data, to: <TestDevice>[phone]);
        await newcomer.sync();
        expect(world.itemExists(id), isTrue);

        await phone.sync();
        expect(phone.eventsOf<ItemReceived>(), isEmpty);
        final DevicePending pending = phone.eventsOf<DevicePending>().single;
        expect(pending.record.id, newcomer.id);

        await phone.engine.approveDevice(pending.record);
        await phone.sync();
        expect(await phone.received(id), data);
        // Der Mac übernimmt die Zulassung des Handys ohne eigene Frage.
        await mac.sync();
        expect(mac.engine.lastDeviceView!.trusted.containsKey(newcomer.id), isTrue);
        expect(mac.engine.lastDeviceView!.pending, isEmpty);
      },
    );

    test(
      'Replay: altes Element erneut auf den Server gelegt → nicht noch einmal empfangen',
      () async {
        final String id = await mac.sendFile(randomBytes(30), to: <TestDevice>[phone]);
        await mac.sync();
        final Map<String, Uint8List> copy = <String, Uint8List>{
          for (final String path in world.fake.pathsUnder(ServerPaths.itemDir(id)))
            path: world.fake.file(path)!,
        };
        await phone.sync();
        await mac.sync();
        await phone.engine.consume(id);
        expect(world.itemExists(id), isFalse);

        copy.forEach(world.fake.plant);
        await expectDone(phone.sync(foreground: true));
        expect(phone.eventsOf<ItemReceived>().length, 1);
        expect(await phone.store.inbox(), isEmpty);
      },
    );

    test('gefälschte Bestätigung → Sender zeigt nicht „zugestellt"', () async {
      final String id = await mac.sendFile(randomBytes(30), to: <TestDevice>[phone]);
      await mac.sync();
      world.fake.plant(ServerPaths.ackFile(id, phone.id), randomBytes(120));
      await expectDone(mac.sync());
      await expectDone(mac.sync());
      expect(mac.eventsOf<OutboxFinished>(), isEmpty);
      expect((await mac.store.outboxEntry(id))!.state!.delivered, isEmpty);
    });

    test('Bestätigung eines anderen Geräts unter dem Namen des Empfängers → abgelehnt', () async {
      final TestDevice tablet = await world.addDevice('Tablet');
      final String id = await mac.sendFile(randomBytes(30), to: <TestDevice>[phone]);
      await mac.sync();
      final Ack forged = Ack(
        itemId: id,
        deviceId: phone.id,
        receivedAt: world.clock(),
        declined: false,
      );
      world.fake.plant(
        ServerPaths.ackFile(id, phone.id),
        await sealSigned(
          key: tablet.identity.keys.meta,
          aad: Aad.ack(id, phone.id),
          body: forged.toJson(),
          signer: tablet.identity.keyPair,
        ),
      );
      await mac.sync();
      expect(mac.eventsOf<OutboxFinished>(), isEmpty);
    });
  });

  group('Aufräumen (D18, PROTOCOL §5)', () {
    late TestDevice tablet;

    setUp(() async => tablet = await world.addDevice('Tablet'));

    test(
      'alle haben bestätigt, Sender bleibt weg → nach 60 min löscht ein anderes Gerät',
      () async {
        final String id = await mac.sendFile(randomBytes(30), to: <TestDevice>[phone]);
        await mac.sync();
        await phone.sync();
        world.advance(const Duration(minutes: 59));
        await tablet.sync();
        expect(world.itemExists(id), isTrue);
        world.advance(const Duration(minutes: 2));
        await tablet.sync();
        expect(world.itemExists(id), isFalse);

        // Sender kommt zurück: Element ist weg, Bestätigung nie gesehen → ehrlich „entfernt".
        await mac.sync();
        expect(mac.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.removed);
      },
    );

    test('nie abgeholt → nach 7 Tagen weg; Empfänger lädt danach nichts mehr', () async {
      final String id = await mac.sendFile(randomBytes(30), to: <TestDevice>[phone]);
      await mac.sync();
      world.advance(const Duration(days: 7, minutes: 1));
      await tablet.sync();
      expect(world.itemExists(id), isFalse);
      await phone.sync();
      expect(phone.eventsOf<ItemReceived>(), isEmpty);
      await mac.sync();
      expect(mac.eventsOf<OutboxFinished>().single.outcome, HistoryOutcome.expired);
    });

    test('abgebrochener Upload (kein Manifest) → nach 24 h weg', () async {
      final String orphan = randomId();
      world.fake.plant(ServerPaths.chunkFile(orphan, 0), randomBytes(50));
      await tablet.sync();
      expect(world.itemExists(orphan), isTrue);
      world.advance(const Duration(hours: 25));
      await tablet.sync();
      expect(world.itemExists(orphan), isFalse);
    });

    test('angebotenes Element läuft ab → Angebot verschwindet', () async {
      final String id = await mac.sendFile(randomBytes(30), to: null);
      await mac.sync();
      await phone.sync();
      expect(phone.eventsOf<ItemOffered>().length, 1);
      world.advance(const Duration(days: 8));
      await phone.sync();
      expect(world.itemExists(id), isFalse);
      expect(await phone.store.inbox(), isEmpty);
      expect(phone.eventsOf<IncomingDropped>().single.entry.itemId, id);
    });

    test('ruhiger Abruf: nur zwei Anfragen, solange sich nichts ändert', () async {
      // Drei fremde Elemente liegen für das (abwesende) Handy auf dem Server.
      for (int i = 0; i < 3; i++) {
        await mac.sendFile(randomBytes(20), to: <TestDevice>[phone]);
      }
      await mac.sync();
      await tablet.sync();
      final int before = world.fake.requests.length;
      await tablet.sync();
      await tablet.sync();
      expect(world.fake.requests.sublist(before), <String>[
        'PROPFIND /${ServerPaths.itemsDir}',
        'PROPFIND /${ServerPaths.devicesDir}',
        'PROPFIND /${ServerPaths.itemsDir}',
        'PROPFIND /${ServerPaths.devicesDir}',
      ]);
      // Nach dem Prüfintervall wird jedes Element einmal neu angesehen.
      world.advance(config.remoteRecheckInterval);
      final int mark = world.fake.requests.length;
      await tablet.sync();
      expect(world.fake.requests.length - mark, 2 + 3);
    });

    test(
      'Sender fragt in jedem Lauf nach Bestätigungen, lädt das Manifest aber nur einmal',
      () async {
        await mac.sendFile(randomBytes(20), to: <TestDevice>[phone]);
        await mac.sync();
        final int manifestGets = world.fake.count('GET', 'manifest.bin');
        await mac.sync();
        await mac.sync();
        expect(world.fake.count('GET', 'manifest.bin') - manifestGets, lessThanOrEqualTo(1));
      },
    );
  });

  group('Grenzen', () {
    test('über der Grenze ohne WLAN: wartet auf „trotzdem senden", danach WebDAV (D9)', () async {
      const int limit = 100 * 1000;
      final TestWorld big = await TestWorld.start();
      final TestDevice a = await big.addDevice('A');
      final TestDevice b = await big.addDevice('B');
      final List<SyncEvent> events = <SyncEvent>[];
      final StreamSubscription<SyncEvent> sub = a.engine.events.listen(events.add);
      addTearDown(sub.cancel);
      final String id = await a.sendFile(Uint8List(limit + 1), to: <TestDevice>[b]);

      await a.sync(askAbove: limit);
      expect(big.itemExists(id), isFalse);
      expect(a.engine.lastHeld, <String, HeldWay>{id: HeldWay.webdav});
      expect(events.whereType<OutboxHeld>().map((OutboxHeld e) => e.itemId), <String>[id]);

      await a.sync(askAbove: limit);
      expect(events.whereType<OutboxHeld>(), hasLength(1), reason: 'nur einmal melden');

      await a.engine.approveLarge(id);
      await a.sync(askAbove: limit);
      expect(big.itemExists(id), isTrue);
      expect(a.engine.lastHeld, isEmpty);
    });

    test('Gerät ohne Einrichtung → notSetUp', () async {
      final Identity stranger = await world.newIdentity('Fremd');
      final WebDavClient dav = WebDavClient(baseUrl: world.baseUrl, user: 'user', password: 'pass');
      addTearDown(dav.close);
      final LocalStore store = await tempStore();
      final SyncEngine engine = SyncEngine(
        identity: stranger,
        store: store,
        dav: dav,
        peers: Peers(identity: stranger, store: store, friends: FriendBook(MemorySecretStore())),
        clock: world.clock,
      );
      expect(
        (await engine.run(
          foreground: true,
          askAbove: null,
          webdavMax: config.webdavMaxBytesDefault,
          ttls: testTtls,
        )).stop,
        SyncStop.notSetUp,
      );
    });

    test('Uhr des Geräts geht falsch: Fristen folgen der Serveruhr', () async {
      final String id = await mac.sendText('uhr');
      await mac.sync();
      // Handy-Uhr geht 3 Stunden vor; der Server hält das Element für frisch.
      final SyncEngine skewed = SyncEngine(
        identity: phone.identity,
        store: phone.store,
        dav: phone.dav,
        peers: phone.peers,
        clock: () => world.clock().add(const Duration(hours: 3)),
        chunkBytes: testChunkBytes,
      );
      addTearDown(skewed.dispose);
      await skewed.run(
        foreground: false,
        askAbove: null,
        webdavMax: config.webdavMaxBytesDefault,
        ttls: testTtls,
      );
      expect(utf8.decode(await phone.received(id)), 'uhr');
    });
  });
}

/// Legt ein vollständiges, korrekt verschlüsseltes Element auf den Server, dessen Manifest
/// [claimedSender] nennt, aber von [signer] unterschrieben ist.
Future<String> plantForgedItem(
  TestWorld world, {
  required Identity signer,
  required String claimedSender,
  required String recipient,
}) async {
  final String id = randomId();
  final Uint8List data = randomBytes(40);
  final Manifest manifest = Manifest(
    itemId: id,
    sender: claimedSender,
    recipients: <String>[recipient],
    createdAt: world.clock(),
    kind: ItemKind.file,
    clipboard: false,
    ttlSec: null,
    batchId: null,
    name: 'falsch.bin',
    mime: 'application/octet-stream',
    size: data.length,
    sha256: Uint8List.fromList(hash.sha256.convert(data).bytes),
    chunkSize: testChunkBytes,
    chunkCount: 1,
    dek: randomBytes(32),
  );
  world.fake.plant(
    ServerPaths.chunkFile(id, 0),
    await sealChunk(dek: manifest.dek, itemId: id, index: 0, isLast: true, plaintext: data),
  );
  world.fake.plant(
    ServerPaths.manifestFile(id),
    await sealSigned(
      key: signer.keys.meta,
      aad: Aad.manifest(id),
      body: manifest.toJson(),
      signer: signer.keyPair,
    ),
  );
  return id;
}
