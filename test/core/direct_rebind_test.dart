// WHAT: Empfang umhängen (Vordergrund/Hintergrund): laufende Übertragung läuft weiter, neue Verbindungen gibt es nur an den neuen Adressen.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/executor.dart';

import '../support/raw_http.dart';
import '../support/world.dart';

void main() {
  late TestWorld world;
  late TestDevice mac;
  late TestDevice phone;
  late CuttingProxy proxy;

  setUp(() async {
    world = await TestWorld.start();
    mac = await world.addDevice('Mac', direct: true);
    phone = await world.addDevice('Handy', direct: true);
    proxy = await CuttingProxy.start(mac.port);
    addTearDown(proxy.close);
    await phone.stopServer();
    await phone.learn(mac, port: proxy.port);
  });

  test('Adresse fällt mitten in der Übertragung weg → läuft zu Ende, ohne WebDAV', () async {
    final String id = await phone.sendFile(randomBytes(5 * testChunkBytes), to: <TestDevice>[mac]);
    proxy.holdAt('/chunk-00002 ');
    final Future<SyncReport> running = phone.sync();
    await proxy.held;
    await mac.direct.server!.rebind(const <InternetAddress>[]);
    expect(mac.direct.server!.listening, isEmpty);
    proxy.release();
    expect((await running).stop, SyncStop.done);

    expect((await mac.store.inboxEntry(id))?.status, isNot(InboxStatus.downloading));
    expect(world.fake.count('PUT', '/items/'), 0);
    // Neue Verbindungen nimmt der Mac nicht mehr an.
    await expectLater(Socket.connect('127.0.0.1', mac.port), throwsA(isA<SocketException>()));
  });

  test('Port zu → über die noch offene Verbindung (Keep-Alive) kommt nichts Neues', () async {
    final String first = await phone.sendFile(randomBytes(testChunkBytes), to: <TestDevice>[mac]);
    expect((await phone.sync()).stop, SyncStop.done);
    expect(world.fake.count('PUT', '/items/'), 0);
    expect((await mac.store.inboxEntry(first))?.status, isNot(InboxStatus.downloading));

    await mac.direct.server!.rebind(const <InternetAddress>[]);
    final String second = await phone.sendFile(randomBytes(testChunkBytes), to: <TestDevice>[mac]);
    expect((await phone.sync()).stop, SyncStop.done);
    // Nicht direkt angenommen → über WebDAV.
    expect(world.fake.count('PUT', '/items/'), greaterThan(0));
    expect(await mac.store.inboxEntry(second), isNull);
  });

  test('Adresse kommt dazu → gleicher Port, bestehende bleiben', () async {
    final int port = mac.port;
    await mac.direct.server!.rebind(<InternetAddress>[
      InternetAddress('127.0.0.1'),
      InternetAddress('127.0.0.2'),
    ]);
    expect(mac.direct.server!.listening, <String>['127.0.0.1', '127.0.0.2']);
    expect(mac.port, port);
    (await Socket.connect('127.0.0.2', port)).destroy();
  });
}
