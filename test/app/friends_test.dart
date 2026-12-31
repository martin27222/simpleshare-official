// WHAT: Freunde in der App (PLAN D45): zwei Knoten ohne gemeinsame Gruppe koppeln, bestätigen, verwerfen.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/pair_client.dart';
import 'package:simpleshare/core/friends/pairing.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

import '../support/fake_port.dart';
import '../support/harness.dart';
import '../support/world.dart';

Future<AppNode> _node(String name) async {
  final TestWorld world = await TestWorld.local();
  final Member member = await world.addMember(name);
  final AppNode node = await AppNode.start(
    identity: member.identity,
    store: member.store,
    settingsStore: SettingsStore(await tempDir(), DevicePlatform.linux),
    port: FakePort(),
    secrets: MemorySecretStore(),
    policy: testPolicy,
    clock: world.clock,
    directPort: 0,
    chunkBytes: testChunkBytes,
  );
  addTearDown(node.dispose);
  await node.setAppOpen(true);
  return node;
}

PairPeer _peerOf(AppNode node) => PairPeer(
  route: DirectRoute(ip: '127.0.0.1', port: node.receivePort!, kind: AddressKind.lan),
  id: node.identity.deviceId,
  name: node.identity.name,
);

void main() {
  test('koppeln, beide bestätigen → jeder hat den anderen als Freund', () async {
    final AppNode anna = await _node('Anna');
    final AppNode ben = await _node('Ben');
    expect(anna.friends.canPair, isTrue);
    anna.friends.open();
    ben.friends.open();

    expect(await anna.friends.pair(_peerOf(ben)), isTrue);
    final PairCandidate mine = anna.friends.window.candidates.single;
    final PairCandidate theirs = ben.friends.window.candidates.single;
    expect(mine.words, theirs.words);

    expect(await anna.friends.confirm(mine.attempt), isTrue);
    expect(await ben.friends.confirm(theirs.attempt), isTrue);
    final Friend annasFriend = (await anna.friends.all()).single;
    final Friend bensFriend = (await ben.friends.all()).single;
    expect(annasFriend.device.id, ben.identity.deviceId);
    expect(bensFriend.device.id, anna.identity.deviceId);
    expect(annasFriend.master, bensFriend.master);
    expect(anna.friends.window.candidates, isEmpty);
  });

  test('„Stimmt nicht“ und Bildschirm zu speichern nichts', () async {
    final AppNode anna = await _node('Anna');
    final AppNode ben = await _node('Ben');
    anna.friends.open();
    ben.friends.open();
    await anna.friends.pair(_peerOf(ben));

    anna.friends.reject(anna.friends.window.candidates.single.attempt);
    final String bens = ben.friends.window.candidates.single.attempt;
    ben.friends.close();
    expect(await ben.friends.confirm(bens), isFalse);
    expect(await anna.friends.all(), isEmpty);
    expect(await ben.friends.all(), isEmpty);
  });

  test('ohne offenes Fenster beim anderen: koppeln scheitert', () async {
    final AppNode anna = await _node('Anna');
    final AppNode ben = await _node('Ben');
    anna.friends.open();
    expect(await anna.friends.pair(_peerOf(ben)), isFalse);
    expect(anna.friends.window.candidates, isEmpty);
  });

  test('umbenennen und entfernen ändern nur diese Seite', () async {
    final AppNode anna = await _node('Anna');
    final AppNode ben = await _node('Ben');
    anna.friends.open();
    ben.friends.open();
    await anna.friends.pair(_peerOf(ben));
    await anna.friends.confirm(anna.friends.window.candidates.single.attempt);
    await ben.friends.confirm(ben.friends.window.candidates.single.attempt);

    await anna.friends.rename(ben.identity.deviceId, 'Benni');
    expect((await anna.friends.all()).single.device.name, 'Benni');
    await anna.friends.remove(ben.identity.deviceId);
    expect(await anna.friends.all(), isEmpty);
    expect((await ben.friends.all()).single.device.name, 'Anna');
  });

  test('Speichern scheitert (Liste voll): Ergebnis bleibt stehen', () async {
    final AppNode anna = await _node('Anna');
    final AppNode ben = await _node('Ben');
    anna.friends.open();
    ben.friends.open();
    for (int i = 0; i < config.maxFriends; i++) {
      await anna.friends.book.add(
        Friend(
          device: TrustedDevice(
            id: randomId(),
            name: 'F$i',
            platform: DevicePlatform.linux,
            publicKey: randomBytes(32),
          ),
          master: randomBytes(32),
          addedAt: DateTime.utc(2026),
          alwaysAccept: false,
          pairedBy: randomId(),
          devices: const <TrustedDevice>[],
          devicesAt: null,
        ),
      );
    }
    await anna.friends.pair(_peerOf(ben));
    final String attempt = anna.friends.window.candidates.single.attempt;
    await expectLater(anna.friends.confirm(attempt), throwsStateError);
    expect(anna.friends.window.candidateFor(attempt), isNotNull);
  });
}
