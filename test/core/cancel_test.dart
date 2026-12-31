// WHAT: Abbrechen mit „X" (PROTOCOL §5/§6 „Abbrechen"): Sender bricht ab, Empfänger sagt ab – über WebDAV und den Direktweg, mitten in der Übertragung und danach.  Echte Instanzen, Test-WebDAV.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/executor.dart';

import '../support/raw_http.dart';
import '../support/world.dart';

void main() {
  late TestWorld world;

  setUp(() async => world = await TestWorld.start());

  Future<void> expectDone(Future<SyncReport> report) async =>
      expect((await report).stop, SyncStop.done);

  Future<List<HistoryOutcome>> outcomes(TestDevice device) async =>
      (await device.store.history()).map((HistoryEntry e) => e.outcome).toList();

  int requests(String method, String id, String part) => world.fake.requests
      .where((String r) => r.startsWith('$method ') && r.contains(id) && r.contains(part))
      .length;

  group('über WebDAV', () {
    late TestDevice mac;
    late TestDevice phone;
    late TestDevice tablet;

    setUp(() async {
      mac = await world.addDevice('Mac');
      phone = await world.addDevice('Handy');
      tablet = await world.addDevice('Tablet');
    });

    test('Sender bricht mitten im Hochladen ab → Rest nicht hochgeladen, Ordner weg', () async {
      final String id = await mac.sendFile(
        randomBytes(5 * testChunkBytes),
        to: <TestDevice>[phone],
      );
      world.fake.beforeReply = (String method, String path) async {
        if (method == 'PUT' && path.endsWith('chunk-00001.bin')) {
          await mac.engine.cancelOutbox(id);
        }
      };
      await expectDone(mac.sync());
      expect(requests('PUT', id, 'chunk-'), 2);
      expect(world.itemExists(id), isFalse);
      expect(await mac.store.outbox(), isEmpty);
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelled]);
      expect(mac.engine.transfers.live, isEmpty);
    });

    test('Sender bricht nach dem Hochladen ab → Empfänger: „vom Absender abgebrochen"', () async {
      final String id = await mac.sendFile(
        randomBytes(3 * testChunkBytes),
        to: <TestDevice>[phone, tablet],
      );
      await expectDone(mac.sync());
      await expectDone(phone.sync());
      expect((await phone.store.inboxEntry(id))!.status, InboxStatus.offered);

      await mac.engine.cancelOutbox(id);
      await expectDone(mac.sync());
      expect(world.itemExists(id), isFalse);
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelled]);

      await expectDone(phone.sync());
      expect(await phone.store.inboxEntry(id), isNull);
      expect(await outcomes(phone), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
    });

    test(
      'Empfänger sagen ab → Sender: „vom Empfänger abgebrochen", erst wenn alle es tun',
      () async {
        final String id = await mac.sendFile(
          randomBytes(2 * testChunkBytes),
          to: <TestDevice>[phone, tablet],
        );
        await expectDone(mac.sync());
        await expectDone(phone.sync());
        await expectDone(tablet.sync());

        expect(await phone.engine.declineIncoming(id), isTrue);
        expect(await outcomes(phone), <HistoryOutcome>[HistoryOutcome.cancelled]);
        expect(await phone.engine.declineIncoming(id), isFalse);
        await expectDone(phone.sync());
        expect(world.fake.exists(ServerPaths.ackFile(id, phone.id)), isTrue);
        expect((await phone.store.inboxEntry(id))!.status, InboxStatus.declined);

        await expectDone(mac.sync());
        expect((await mac.store.outboxEntry(id))!.state!.declined, <String>{phone.id});
        expect(await outcomes(mac), isEmpty);

        expect(await tablet.engine.declineIncoming(id), isTrue);
        await expectDone(tablet.sync());
        await expectDone(mac.sync());
        expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
        expect(world.itemExists(id), isFalse);
        // Später: nichts mehr zu tun, nichts wird geladen.
        await expectDone(phone.sync());
        expect(await outcomes(phone), <HistoryOutcome>[HistoryOutcome.cancelled]);
      },
    );

    test('Empfänger bricht mitten im Laden ab → Rest nicht geladen, Daten gelöscht', () async {
      final String id = await mac.sendFile(
        randomBytes(5 * testChunkBytes),
        to: <TestDevice>[phone],
      );
      await expectDone(mac.sync());
      world.fake.beforeReply = (String method, String path) async {
        if (method == 'GET' && path.endsWith('chunk-00001.bin')) {
          await phone.engine.declineIncoming(id);
        }
      };
      await expectDone(phone.sync());
      world.fake.beforeReply = null;
      expect(requests('GET', id, 'chunk-'), 2);
      expect(await phone.store.inboxDataFile(id).exists(), isFalse);
      expect(phone.engine.transfers.live, isEmpty);
      expect(world.fake.exists(ServerPaths.ackFile(id, phone.id)), isTrue);

      await expectDone(mac.sync());
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
    });
  });

  group('über den Direktweg', () {
    late TestDevice mac; // Empfänger.
    late TestDevice phone; // Sender.
    late CuttingProxy proxy;

    setUp(() async {
      mac = await world.addDevice('Mac', direct: true);
      phone = await world.addDevice('Handy', direct: true);
      proxy = await CuttingProxy.start(mac.port);
      addTearDown(proxy.close);
      // WHY ohne eigenen Empfang: sonst nennt der Mac dem Handy den echten Port (am Zwischenstück
      // vorbei), s. direct_sync_test.
      await phone.stopServer();
      await phone.learn(mac, port: proxy.port);
    });

    int uploads() => world.fake.count('PUT', '/items/');

    test('Sender bricht zwischen zwei Chunks ab → Empfänger erfährt es sofort', () async {
      final String id = await phone.sendFile(
        randomBytes(5 * testChunkBytes),
        to: <TestDevice>[mac],
      );
      proxy.holdAt('/chunk-00001 ');
      final Future<SyncReport> running = phone.sync();
      await proxy.held;
      await phone.engine.cancelOutbox(id);
      proxy.release();
      await expectDone(running);

      expect(await outcomes(phone), <HistoryOutcome>[HistoryOutcome.cancelled]);
      expect(await mac.store.inboxEntry(id), isNull);
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
      expect(uploads(), 0);
    });

    test('Empfänger sagt zwischen zwei Chunks ab → Sender hört auf, kein WebDAV', () async {
      final String id = await phone.sendFile(
        randomBytes(5 * testChunkBytes),
        to: <TestDevice>[mac],
      );
      proxy.holdAt('/chunk-00001 ');
      final Future<SyncReport> running = phone.sync();
      await proxy.held;
      expect(await mac.engine.declineIncoming(id), isTrue);
      proxy.release();
      await expectDone(running);

      expect(await outcomes(phone), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelled]);
      expect((await mac.store.inboxEntry(id))!.status, InboxStatus.declined);
      expect(uploads(), 0);
    });
  });

  group('Abbruch-Nachricht des Senders (Direkt-Server)', () {
    late TestDevice mac;
    late TestDevice phone;
    late TestDevice tablet;

    setUp(() async {
      mac = await world.addDevice('Mac', direct: true);
      phone = await world.addDevice('Handy', direct: true);
      tablet = await world.addDevice('Tablet');
    });

    Future<DirectResult> sendOneChunkThenCancel(TestItem item, TestDevice signer) {
      int asked = 0;
      return phone.direct.client.send(
        route: DirectRoute(ip: '127.0.0.1', port: mac.port, kind: AddressKind.lan),
        peer: groupPeer(mac),
        manifest: item.manifest,
        sealedManifest: item.sealedManifest,
        sealedChunk: (int i) async => item.chunks[i],
        onBytes: ignoreBytes,
        stop: () => asked++ >= 1,
        switchRoute: () => false,
        sealedCancel: () => sealSigned(
          key: signer.identity.keys.meta,
          aad: Aad.cancel(item.id),
          body: SenderCancel(itemId: item.id, sender: phone.id).toJson(),
          signer: signer.identity.keyPair,
        ),
      );
    }

    test('echt signiert → Teil verworfen, „vom Absender abgebrochen"', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
      expect(await sendOneChunkThenCancel(item, phone), isA<DirectStopped>());
      expect(await mac.store.inboxEntry(item.id), isNull);
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
    });

    test('von einem anderen Gerät signiert → wirkungslos', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
      expect(await sendOneChunkThenCancel(item, tablet), isA<DirectStopped>());
      final InboxEntry? entry = await mac.store.inboxEntry(item.id);
      expect(entry!.status, InboxStatus.downloading);
      expect(entry.doneChunks, <int>{0});
      expect(await outcomes(mac), isEmpty);
    });

    Future<bool> cancelLater(TestItem item) async => phone.direct.client.cancel(
      route: DirectRoute(ip: '127.0.0.1', port: mac.port, kind: AddressKind.lan),
      peer: groupPeer(mac),
      itemId: item.id,
      sealedCancel: await sealSigned(
        key: phone.identity.keys.meta,
        aad: Aad.cancel(item.id),
        body: SenderCancel(itemId: item.id, sender: phone.id).toJson(),
        signer: phone.identity.keyPair,
      ),
    );

    test('außerhalb einer Übertragung (neue Session) → Teil verworfen', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
      await mac.engine.inbox.open(item.manifest, direct: true);
      expect(await cancelLater(item), isTrue);
      expect(await mac.store.inboxEntry(item.id), isNull);
      expect(await outcomes(mac), <HistoryOutcome>[HistoryOutcome.cancelledByPeer]);
      expect((await mac.store.seen()).keys, contains(item.id));
    });

    test('nichts (mehr) da → angenommen, ohne Verlauf', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
      expect(await cancelLater(item), isTrue);
      expect(await outcomes(mac), isEmpty);
    });

    test('liegengebliebener Direkt-Rest verfällt → darf später erneut kommen', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
      await mac.engine.inbox.open(item.manifest, direct: true);
      await mac.engine.inbox.drop(item.id, HistoryOutcome.expired);
      expect(await mac.store.inboxEntry(item.id), isNull);
      expect((await mac.store.seen()).keys, isNot(contains(item.id)));
    });

    test('nach Absage antwortet schon das Manifest mit der Absage', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
      await mac.engine.inbox.open(item.manifest, direct: true);
      expect(await mac.engine.declineIncoming(item.id), isTrue);
      final DirectResult result = await sendOneChunkThenCancel(item, phone);
      final Uint8List sealed = (result as DirectDeclined).ack;
      final SignedEnvelope envelope = await openSigned(
        key: phone.identity.keys.meta,
        aad: Aad.ack(item.id, mac.id),
        sealed: sealed,
      );
      expect(await envelope.isSignedBy(mac.identity.keyPair.publicKey), isTrue);
      expect(Ack.fromJson(envelope.body).declined, isTrue);
    });
  });
}
