// WHAT: Wechsel auf einen schnelleren Weg mitten in der Übertragung (PLAN D38): Tailnet → WLAN und WebDAV-Upload → direkt, jeweils an der nächsten Chunk-Grenze.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/sync/progress.dart';

import '../support/raw_http.dart';
import '../support/world.dart';

void main() {
  late TestWorld world;
  late TestDevice mac;
  late TestDevice phone;
  late CuttingProxy proxy;
  late DirectRoute lan;

  setUp(() async {
    world = await TestWorld.start();
    mac = await world.addDevice('Mac', direct: true);
    phone = await world.addDevice('Handy', direct: true);
    await phone.stopServer();
    proxy = await CuttingProxy.start(mac.port);
    addTearDown(proxy.close);
    // WLAN-Adresse des Macs ist bekannt, antwortet aber gerade nicht (App im Hintergrund).
    lan = DirectRoute(ip: '127.0.0.2', port: mac.port, kind: AddressKind.lan);
    phone.direct.reachability.record(mac.id, lan, ok: false);
  });

  int uploads() => world.fake.count('PUT', '/items/');

  test('Tailnet läuft, WLAN wird erreichbar → Wechsel auf WLAN, kein WebDAV', () async {
    final DirectRoute tail = DirectRoute(
      ip: '127.0.0.1',
      port: proxy.port,
      kind: AddressKind.tailnet,
    );
    phone.direct.reachability.record(mac.id, tail, ok: true);
    final Uint8List data = randomBytes(8 * testChunkBytes);
    final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
    proxy.holdAt('/chunk-00002 ');
    final Future<SyncReport> running = phone.sync();
    await proxy.held;
    await mac.direct.server!.rebind(<InternetAddress>[
      InternetAddress('127.0.0.1'),
      InternetAddress('127.0.0.2'),
    ]);
    await phone.engine.checkUpgradesNow();
    proxy.release();
    expect((await running).stop, SyncStop.done);

    expect(await mac.received(id), data);
    expect(uploads(), 0);
    final HistoryEntry entry = (await phone.store.history()).singleWhere(
      (HistoryEntry e) => e.itemId == id,
    );
    expect(entry.outcome, HistoryOutcome.delivered);
    expect(entry.transfers[mac.id]!.way, TransferWay.wifi);
  });

  test('WebDAV-Upload läuft, WLAN wird erreichbar → Upload hält an, direkt weiter', () async {
    final Uint8List data = randomBytes(8 * testChunkBytes);
    final String id = await phone.sendFile(data, to: <TestDevice>[mac]);
    world.fake.beforeReply = (String method, String path) async {
      if (method == 'PUT' && path.contains('chunk-00002')) {
        world.fake.beforeReply = null;
        await mac.direct.server!.rebind(<InternetAddress>[
          InternetAddress('127.0.0.1'),
          InternetAddress('127.0.0.2'),
        ]);
        await phone.engine.checkUpgradesNow();
      }
    };
    expect((await phone.sync()).stop, SyncStop.done);

    expect(await mac.received(id), data);
    expect(uploads(), lessThan(8));
    final HistoryEntry entry = (await phone.store.history()).singleWhere(
      (HistoryEntry e) => e.itemId == id,
    );
    expect(entry.outcome, HistoryOutcome.delivered);
    expect(entry.transfers[mac.id]!.way, TransferWay.wifi);
    expect(world.itemExists(id), isFalse);
  });

  test(
    '„X" während der Prüfung auf einen schnelleren Weg → abgebrochen, nichts zugestellt',
    () async {
      final DirectRoute tail = DirectRoute(
        ip: '127.0.0.1',
        port: proxy.port,
        kind: AddressKind.tailnet,
      );
      phone.direct.reachability.record(mac.id, tail, ok: true);
      final String id = await phone.sendFile(
        randomBytes(8 * testChunkBytes),
        to: <TestDevice>[mac],
      );
      proxy.holdAt('/chunk-00002 ');
      final Future<SyncReport> running = phone.sync();
      await proxy.held;
      await Future.wait(<Future<void>>[
        phone.engine.checkUpgradesNow(),
        phone.engine.cancelOutbox(id),
      ]);
      proxy.release();
      expect((await running).stop, SyncStop.done);

      final HistoryEntry entry = (await phone.store.history()).singleWhere(
        (HistoryEntry e) => e.itemId == id,
      );
      expect(entry.outcome, HistoryOutcome.cancelled);
      expect(uploads(), 0);
    },
  );

  test('Client: Wechsel an der Chunk-Grenze ohne Abbruch → Empfänger behält seinen Teil', () async {
    final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(3000));
    int asked = 0;
    final DirectResult result = await phone.direct.client.send(
      route: DirectRoute(ip: '127.0.0.1', port: mac.port, kind: AddressKind.tailnet),
      peer: groupPeer(mac),
      manifest: item.manifest,
      sealedManifest: item.sealedManifest,
      sealedChunk: (int i) async => item.chunks[i],
      onBytes: ignoreBytes,
      stop: () => false,
      switchRoute: () => asked++ >= 1,
      sealedCancel: () => throw StateError('kein Abbruch erwartet'),
    );
    expect(result, isA<DirectSwitched>());
    final InboxEntry? entry = await mac.store.inboxEntry(item.id);
    expect(entry!.status, InboxStatus.downloading);
    expect(entry.doneChunks, <int>{0});
  });
}
