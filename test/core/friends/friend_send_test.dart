// WHAT: Senden zwischen Freunden (PLAN D45, Plan F_freunde E5–E10): zwei Welten ohne gemeinsame Gruppe, eine mit WebDAV, eine ohne Konto; alles läuft über den echten Direktweg auf 127.0.0.1.

import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/pair_client.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';
import 'package:simpleshare/core/sync/events.dart';

import '../../support/harness.dart';
import '../../support/world.dart';

void main() {
  late TestWorld home;
  late TestWorld away;
  late TestDevice phone; // Gruppe mit WebDAV
  late TestDevice friend; // Gerät ohne Konto

  setUp(() async {
    home = await TestWorld.start(now: DateTime.now().toUtc());
    away = await TestWorld.local();
    phone = await home.addDevice('Handy', direct: true);
    friend = await away.addDevice('Freund', direct: true);
    await befriend(phone, friend);
    // WHY nach jedem `learn` beide Welten beruhigen: die Gegenprüfung des anderen schreibt sonst
    // gleichzeitig mit `learn` in `addresses.json` (Test-Abkürzung ohne Discovery-Reihenfolge).
    Future<void> settle() async {
      for (int i = 0; i < 2; i++) {
        await home.settleDiscovery();
        await away.settleDiscovery();
      }
    }

    await phone.learn(friend);
    await settle();
    await friend.learn(phone);
    await settle();
  });

  Future<String> fileTo(TestDevice from, TestDevice to, List<int> bytes) => enqueueFile(
    from.store,
    data: Stream<List<int>>.value(bytes),
    name: 'foto.jpg',
    mime: 'image/jpeg',
    batchId: null,
    target: SendToFriend(to.id),
    clock: from.world.clock,
  );

  Future<HistoryEntry?> historyOf(TestDevice device, String id) async =>
      (await device.store.history()).where((HistoryEntry h) => h.itemId == id).firstOrNull;

  DirectRoute routeTo(TestDevice d) =>
      DirectRoute(ip: '127.0.0.1', port: d.port, kind: AddressKind.lan);

  test('Gruppe → Freund: Datei kommt direkt an, WebDAV bleibt leer', () async {
    final Uint8List data = randomBytes(3000);
    final String id = await fileTo(phone, friend, data);
    await phone.sync();
    expect(await friend.received(id), data);
    expect(friend.eventsOf<ItemReceived>(), hasLength(1));
    expect(home.itemExists(id), isFalse);
    expect((await historyOf(phone, id))?.outcome, HistoryOutcome.delivered);
    expect(await phone.store.outbox(), isEmpty);
  });

  test('Freund ohne Konto → Gruppe: Text kommt an', () async {
    final String id = await enqueueText(
      friend.store,
      'hallo',
      target: SendToFriend(phone.id),
      clock: away.clock,
    );
    await friend.sync();
    expect(utf8.decode(await phone.received(id)), 'hallo');
    expect(home.itemExists(id), isFalse);
  });

  test('Freund nicht erreichbar: wartet ohne Upload, nach der Wartefrist „abgelaufen“', () async {
    await friend.stopServer();
    final String id = await fileTo(phone, friend, randomBytes(10));
    await phone.sync();
    expect(home.itemExists(id), isFalse);
    expect(await phone.store.outbox(), hasLength(1));
    home.advance(const Duration(seconds: config.uploadWaitDefaultSeconds + 1));
    await phone.sync();
    expect((await historyOf(phone, id))?.outcome, HistoryOutcome.expired);
    expect(home.itemExists(id), isFalse);
  });

  test('entfernter Freund: Element lässt sich nicht senden', () async {
    await phone.friends.remove(friend.id);
    final String id = await fileTo(phone, friend, randomBytes(10));
    await phone.sync();
    expect((await historyOf(phone, id))?.failure, FailureReason.notSendable);
    expect(home.itemExists(id), isFalse);
  });

  /// Der Freund sendet [item] von Hand (Protokoll Schritt für Schritt) an das Handy.
  Future<DirectResult> friendSends(TestItem item) async => friend.direct.client.send(
    route: routeTo(phone),
    peer: (await friend.peers.friend(phone.id))!,
    manifest: item.manifest,
    sealedManifest: item.sealedManifest,
    sealedChunk: (int i) async => item.chunks[i],
    onBytes: (int _) {},
    stop: () => false,
    switchRoute: () => false,
    sealedCancel: () async => throw StateError('kein Abbruch erwartet'),
  );

  Future<TestItem> friendItem(List<int> data, {String? id}) async {
    final Peer meAtPhone = (await phone.peers.friend(friend.id))!;
    return TestItem.build(friend, <TestDevice>[phone], data, keys: meAtPhone.keys, itemId: id);
  }

  test('Server weist „an mehrere“ vom Freund ab (E9)', () async {
    final Peer meAtPhone = (await phone.peers.friend(friend.id))!;
    Future<DirectResult> send(TestItem item) => friendSends(item);
    final TestItem many = await TestItem.build(
      friend,
      <TestDevice>[phone, friend],
      randomBytes(5),
      keys: meAtPhone.keys,
    );
    expect(await send(many), isA<DirectFailed>());
    expect(await phone.store.inbox(), isEmpty);
  });

  test('je Freund höchstens 1 offenes Element; das nächste nach dem Abholen (E10)', () async {
    final String first = await fileTo(friend, phone, randomBytes(10));
    await friend.sync();
    expect(await phone.received(first), hasLength(10));
    final String second = await fileTo(friend, phone, randomBytes(20));
    await friend.sync();
    expect(await friend.store.outboxEntry(second), isNotNull, reason: 'wartet, 409');
    await phone.engine.consume(first);
    await friend.sync();
    expect(await phone.received(second), hasLength(20));
  });

  test('Schlüssel des Freundes gilt nur für ihn: anderes Gerät damit → keine Antwort', () async {
    // Ein zweites Gerät aus der Welt des Freundes kennt denselben K_pair (hier: kopiert), hat aber
    // eine andere ID.  Der Server nimmt den Freundesschlüssel nur unter der ID des Freundes an.
    final TestDevice sibling = await away.addDevice('Geschwister', direct: true);
    final Peer stolen = (await friend.peers.friend(phone.id))!;
    expect(await sibling.direct.client.hello(routeTo(phone), stolen), isNull);
    expect(await friend.direct.client.hello(routeTo(phone), stolen), isNotNull);
  });

  test('entfernter Freund bekommt keine Antwort mehr', () async {
    final Peer old = (await friend.peers.friend(phone.id))!;
    await phone.friends.remove(friend.id);
    expect(await friend.direct.client.hello(routeTo(phone), old), isNull);
  });

  test(
    'Gruppenschlüssel hilft dem Freund nicht: hello mit eigenem Gruppenschlüssel → nichts',
    () async {
      final Peer wrongKeys = Peer(
        device: (await friend.peers.friend(phone.id))!.device,
        keys: friend.identity.keys,
        friendId: null,
      );
      expect(await friend.direct.client.hello(routeTo(phone), wrongKeys), isNull);
    },
  );

  test('Erreichbarkeit meldet „erreicht“ nur beim Übergang zu erreichbar', () async {
    final Reachability facts = Reachability(clock: home.clock);
    final List<String> reached = <String>[];
    facts.reached.listen(reached.add);
    const DirectRoute route = DirectRoute(ip: '192.168.1.5', port: 1, kind: AddressKind.lan);
    facts.record('a' * 32, route, ok: false);
    facts.record('a' * 32, route, ok: true);
    facts.record('a' * 32, route, ok: true);
    home.advance(config.reachableMaxAge + const Duration(seconds: 1));
    facts.record('a' * 32, route, ok: true);
    await Future<void>.delayed(Duration.zero);
    expect(reached, <String>['a' * 32, 'a' * 32]);
  });

  test('Suche mit Freundesschlüssel sperrt eigene Geräte nicht aus (Gegenprüfung F3a)', () async {
    final TestDevice mac = await home.addDevice('Mac', direct: true);
    await phone.learn(mac);
    await mac.learn(phone);
    await home.settleDiscovery();
    final Peer friendAtMac = Peer(
      device: groupPeer(mac).device,
      keys: (await phone.peers.friend(friend.id))!.keys,
      friendId: friend.id,
    );
    for (int i = 0; i < config.directMaxFailures + 2; i++) {
      expect(await phone.direct.client.hello(routeTo(mac), friendAtMac), isNull);
    }
    expect(await phone.direct.client.hello(routeTo(mac), groupPeer(mac)), isNotNull);
  });

  test('Freund erfährt nichts über Elemente anderer mit derselben ID (Gegenprüfung F3a)', () async {
    final TestDevice mac = await home.addDevice('Mac', direct: true);
    final String id = await mac.sendFile(<int>[1, 2, 3], to: <TestDevice>[phone]);
    await mac.sync();
    await phone.sync();
    expect(await phone.received(id), <int>[1, 2, 3]);
    final DirectResult result = await friendSends(await friendItem(<int>[9], id: id));
    expect(result, isNot(isA<DirectDelivered>()));
  });

  test('zwei Manifeste des Freundes gleichzeitig → höchstens eines kommt an (E10)', () async {
    final List<DirectResult> results = await Future.wait(<Future<DirectResult>>[
      friendSends(await friendItem(randomBytes(10))),
      friendSends(await friendItem(randomBytes(10))),
    ]);
    expect(results.whereType<DirectDelivered>(), hasLength(1));
    expect(await phone.store.inbox(), hasLength(1));
  });

  test('abgerissener Rest des Freundes weicht dem nächsten Element (E10)', () async {
    final TestItem broken = await friendItem(randomBytes(3000));
    int sent = 0;
    await friend.direct.client.send(
      route: routeTo(phone),
      peer: (await friend.peers.friend(phone.id))!,
      manifest: broken.manifest,
      sealedManifest: broken.sealedManifest,
      sealedChunk: (int i) async => broken.chunks[i],
      onBytes: (int _) {},
      stop: () => sent++ >= 1,
      switchRoute: () => false,
      sealedCancel: () async => Uint8List(0),
    );
    expect(await phone.store.inboxEntry(broken.id), isNotNull);
    // Bis `config.directProgressStall` ohne Chunk gilt der Rest als laufend (Fund 3) → 409.
    // WHY Ende der Frist nicht hier: echte Sockets, echter Timer von 1 min.
    expect(await friendSends(await friendItem(<int>[7])), isA<DirectRefused>());
    // Abgerissener Rest ohne laufende Anzeige (z. B. nach Neustart) weicht sofort.
    await phone.stopServer();
    await phone.startServer();
    expect(await friendSends(await friendItem(<int>[7])), isA<DirectDelivered>());
    expect(await phone.store.inboxEntry(broken.id), isNull);
  });

  test('laufende Übertragung des Freundes wird nicht vom nächsten Element abgerissen', () async {
    final TestItem big = await friendItem(randomBytes(3000));
    final Completer<void> hold = Completer<void>();
    final Future<DirectResult> first = friend.direct.client.send(
      route: routeTo(phone),
      peer: (await friend.peers.friend(phone.id))!,
      manifest: big.manifest,
      sealedManifest: big.sealedManifest,
      sealedChunk: (int i) async {
        if (i == 1) {
          await hold.future;
        }
        return big.chunks[i];
      },
      onBytes: (int _) {},
      stop: () => false,
      switchRoute: () => false,
      sealedCancel: () async => throw StateError('kein Abbruch erwartet'),
    );
    // WHY echte Wartezeit: echte Sockets; der erste Chunk muss beim Handy angekommen sein.
    while (!((await phone.store.inboxEntry(big.id))?.doneChunks.isNotEmpty ?? false)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await friendSends(await friendItem(<int>[7])), isA<DirectRefused>());
    hold.complete();
    expect(await first, isA<DirectDelivered>());
  });

  test('entfernter Freund kann ein begonnenes Element nicht weiter hochladen (Fable F6)', () async {
    final TestItem big = await friendItem(randomBytes(3000));
    final Completer<void> hold = Completer<void>();
    final Future<DirectResult> first = friend.direct.client.send(
      route: routeTo(phone),
      peer: (await friend.peers.friend(phone.id))!,
      manifest: big.manifest,
      sealedManifest: big.sealedManifest,
      sealedChunk: (int i) async {
        if (i == 1) {
          await hold.future;
        }
        return big.chunks[i];
      },
      onBytes: (int _) {},
      stop: () => false,
      switchRoute: () => false,
      sealedCancel: () async => throw StateError('kein Abbruch erwartet'),
    );
    // WHY echte Wartezeit: echte Sockets; der erste Chunk muss beim Handy angekommen sein.
    while (!((await phone.store.inboxEntry(big.id))?.doneChunks.isNotEmpty ?? false)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await phone.friends.remove(friend.id);
    hold.complete();
    expect(await first, isNot(isA<DirectDelivered>()));
    expect(await phone.store.inboxEntry(big.id), isNull, reason: 'begonnenes Element verworfen');
  });

  test('Element des Freundes über der Grenze wird abgewiesen', () async {
    phone.direct.conditions = (foreground: false, askAbove: null, friendMaxBytes: 4);
    final TestItem item = await friendItem(randomBytes(5));
    expect(await friendSends(item), isNot(isA<DirectDelivered>()));
    expect(await phone.store.inboxEntry(item.id), isNull);
  });

  test('Eingang merkt sich die Freundschaft (zählt für „1 offenes Element“)', () async {
    final TestItem item = await friendItem(<int>[1, 2]);
    expect(await friendSends(item), isA<DirectDelivered>());
    expect((await phone.store.inboxEntry(item.id))!.friendId, friend.id);
  });

  test('unlesbare Freundesliste: keine Freunde, eigene Geräte laufen weiter', () async {
    final TestDevice mac = await home.addDevice('Mac');
    await phone.sync();
    final MemorySecretStore secrets = MemorySecretStore()..values['friends'] = 'kaputt';
    final Peers broken = Peers(
      identity: phone.identity,
      store: phone.store,
      friends: FriendBook(secrets),
    );
    expect(await broken.friendPeers(), isEmpty);
    expect((await broken.all()).map((Peer p) => p.id), <String>[mac.id]);
  });

  test(
    'Suche nach vielen abwesenden Freunden sperrt weder Fremde noch den Freund aus (Fable F1)',
    () async {
      // Freund wohnt jetzt unter neuer Adresse; ein fremdes Gerät daneben.
      final TestDevice stranger = await (await TestWorld.local()).addDevice('Fremd', direct: true);
      await stranger.stopServer();
      await stranger.startServer(bind: const <String>['127.0.0.3']);
      final DirectRoute old = routeTo(friend);
      await friend.stopServer();
      await friend.startServer(bind: const <String>['127.0.0.4']);
      phone.direct.reachability.reportFailure(friend.id, old);
      final DateTime now = home.clock();
      DeviceAddresses at(int port, {DateTime? seen}) => DeviceAddresses(
        port: port,
        fixed: const <String>[],
        tailnet: null,
        lan: seen == null ? const <String>[] : const <String>['127.0.0.1'],
        presenceAt: null,
        confirmedAt: seen == null ? <String, DateTime>{} : <String, DateTime>{'127.0.0.1': seen},
      );
      KnownAddresses known = KnownAddresses.empty.withDevice(friend.id, at(friend.port, seen: now));
      // Abwesende Freunde, nie gesehen; einer kannte den Port des Fremden.
      for (int i = 0; i < config.maxFriends - 1; i++) {
        final String id = randomId();
        await phone.friends.add(
          Friend(
            device: TrustedDevice(
              id: id,
              name: 'Weg $i',
              platform: DevicePlatform.linux,
              publicKey: randomBytes(32),
            ),
            master: randomBytes(32),
            addedAt: now,
            alwaysAccept: false,
            pairedBy: phone.id,
            devices: const <TrustedDevice>[],
            devicesAt: null,
          ),
        );
        if (i == 0) {
          known = known.withDevice(id, at(stranger.port));
        }
      }
      await phone.store.saveAddresses(known.toJson());
      await phone.direct.discovery.scan();
      expect(
        phone.direct.reachability.hasFresh(friend.id, (DirectRoute r) => r.ip == '127.0.0.4'),
        isTrue,
        reason: 'zuletzt gesehener Freund zuerst',
      );
      // Weitere Suchen im selben Zeitraum: das Budget je Adresse bleibt unter der Sperre.
      for (int i = 0; i < 3; i++) {
        home.advance(config.scanMinInterval);
        await phone.direct.discovery.scan();
      }
      stranger.direct.pairing.open();
      final DirectRoute toStranger = DirectRoute(
        ip: '127.0.0.3',
        port: stranger.port,
        kind: AddressKind.lan,
      );
      expect(
        (await findPairable(phone.direct.client, <DirectRoute>[
          toStranger,
        ])).map((PairPeer p) => p.id),
        <String>[stranger.id],
        reason: 'Fremder sperrt dieses Gerät nicht',
      );
      final DirectRoute toFriend = DirectRoute(
        ip: '127.0.0.4',
        port: friend.port,
        kind: AddressKind.lan,
      );
      expect(
        await phone.direct.client.hello(toFriend, (await phone.peers.friend(friend.id))!),
        isNotNull,
      );
    },
    // WHY: 127.0.0.3/4 sind nur unter Linux ohne Einrichtung eigene Adressen.
    skip: Platform.isLinux ? false : 'braucht weitere Loopback-Adressen (nur Linux)',
  );
}
