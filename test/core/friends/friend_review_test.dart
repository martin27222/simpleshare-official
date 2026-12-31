// WHAT: Gegenprüfung Nacharbeit Freunde: Fälle mit vorgetäuschter ID und Budget der Suche.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

import '../../support/world.dart';

void main() {
  late TestWorld home, away;
  late TestDevice phone, friend, evil;
  late Identity fake; // Gerät von evil mit der ID von friend
  Future<void> settle() async {
    for (int i = 0; i < 2; i++) {
      await home.settleDiscovery();
      await away.settleDiscovery();
    }
  }

  DirectRoute at(int port, [String ip = '127.0.0.1']) =>
      DirectRoute(ip: ip, port: port, kind: AddressKind.lan);

  setUp(() async {
    home = await TestWorld.start(now: DateTime.now().toUtc());
    away = await TestWorld.local();
    phone = await home.addDevice('Handy', direct: true);
    friend = await away.addDevice('Freund', direct: true);
    evil = await (await TestWorld.local()).addDevice('Evil', direct: true);
    await befriend(phone, friend);
    fake = await Identity.create(
      deviceId: friend.id,
      name: 'x',
      platform: DevicePlatform.linux,
      createdAt: home.clock(),
      keyPair: evil.identity.keyPair,
      master: evil.identity.master,
      account: evil.identity.account,
    );
  });
  Future<void> report() async {
    await befriend(phone, evil);
    expect(
      await phone.friends.setDevices(
        evil.id,
        <TrustedDevice>[TrustedDevice.fromRecord(fake.unapprovedRecord())],
        home.clock(),
        excluded: <String>{phone.id},
      ),
      isTrue,
    );
  }

  test('Freund war aus, kommt wieder: gefunden trotz Budget (Nacharbeit 1)', () async {
    await phone.learn(friend);
    await settle();
    await friend.stopServer();
    for (int i = 0; i < config.friendHelloBudget + 1; i++) {
      await phone.direct.discovery.probeKnown();
    }
    await friend.startServer();
    await phone.learn(friend);
    await settle();
    expect(phone.direct.reachability.hasFresh(friend.id, (DirectRoute _) => true), isTrue);
  });

  test(
    'gemeldete ID eines anderen Freundes lenkt dessen Adresse nicht um (Nacharbeit 2)',
    () async {
      await report();
      await friend.stopServer();
      phone.direct.discovery.onHello(
        (await phone.peers.find(friend.id, evil.id))!,
        InternetAddress('127.0.0.1'),
        evil.port,
      );
      await settle();
      expect(phone.direct.reachability.routes()[friend.id] ?? const <DirectRoute>[], isEmpty);
      expect((await phone.direct.discovery.known()).of(friend.id).lan, isEmpty);
    },
  );

  test('Freund A bricht das Element von Freund B nicht ab (Nacharbeit 3)', () async {
    await report();
    final Peer fromB = (await friend.peers.friend(phone.id))!;
    final TestItem item = await TestItem.build(
      friend,
      <TestDevice>[phone],
      randomBytes(3000),
      keys: fromB.keys,
      createdAt: home.clock(),
    );
    await phone.engine.inbox.open(item.manifest, direct: true, friendId: friend.id);
    final DirectClient c = DirectClient(
      identity: fake,
      policy: testPolicy,
      ownPort: () => null,
      stall: const Duration(seconds: 5),
    );
    final Peer to = (await evil.peers.friend(phone.id))!;
    final Uint8List cancel = await sealSigned(
      key: to.keys.meta,
      aad: Aad.cancel(item.id),
      body: SenderCancel(itemId: item.id, sender: friend.id).toJson(),
      signer: fake.keyPair,
    );
    await c.cancel(route: at(phone.port), peer: to, itemId: item.id, sealedCancel: cancel);
    expect(await phone.store.inboxEntry(item.id), isNotNull);
    expect((await phone.store.seen()).containsKey(item.id), isFalse);
  });
}
