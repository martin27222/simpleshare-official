// WHAT: Kopplung mit Freunden über den echten Direkt-Server (PLAN D45, PROTOCOL_FREUNDE.md): Erfolg, Abbruch nach jedem Schritt, Angreifer (falsches Commitment, fremde Signatur, Fenster zu).

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/crypto/x25519.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/direct/wire.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/pair_client.dart';
import 'package:simpleshare/core/friends/pairing.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

import '../../support/raw_http.dart';
import '../../support/world.dart';

DirectRoute _route(TestDevice to) =>
    DirectRoute(ip: '127.0.0.1', port: to.port, kind: AddressKind.lan);

PairPeer _peer(TestDevice to) => PairPeer(route: _route(to), id: to.id, name: to.identity.name);

/// Zwei Geräte ohne gemeinsame Gruppe, jedes mit eigenem Server und Direktweg.
Future<(TestDevice, TestDevice)> _strangers() async {
  final TestWorld left = await TestWorld.start();
  final TestWorld right = await TestWorld.start();
  return (await left.addDevice('Anna', direct: true), await right.addDevice('Ben', direct: true));
}

/// Schritt 1 von Hand: liefert Einmal-Schlüssel und Antwort von R.
Future<(EphemeralKey, PairCommitReply)> _commit(TestDevice from, TestDevice to) async {
  final EphemeralKey eph = await EphemeralKey.generate();
  final Uint8List? reply = await from.direct.client.pairCall(
    _route(to),
    PairStep.commit,
    PairCommit(pairCommitment(eph.publicKey)).encode(),
  );
  return (eph, PairCommitReply.decode(reply!));
}

void main() {
  test(
    'beide offen: gleiche Prüfwörter, jede Seite kennt die andere, gleicher Schlüssel',
    () async {
      final (TestDevice anna, TestDevice ben) = await _strangers();
      anna.direct.pairing.open();
      ben.direct.pairing.open();

      final List<PairPeer> found = await findPairable(anna.direct.client, <DirectRoute>[
        _route(ben),
      ]);
      expect(found.single.id, ben.id);
      expect(found.single.name, 'Ben');

      final PairCandidate? mine = await pairWith(
        client: anna.direct.client,
        identity: anna.identity,
        peer: found.single,
      );
      final PairCandidate theirs = ben.direct.pairing.candidates.single;
      expect(mine!.words, theirs.words);
      expect(mine.words.split(' '), hasLength(config.verificationCodeWords));
      expect(mine.peer.id, ben.id);
      expect(mine.peer.publicKey, ben.identity.keyPair.publicKey);
      expect(theirs.peer.id, anna.id);
      expect(theirs.peer.name, 'Anna');
      expect(mine.master, theirs.master);
    },
  );

  test('Fenster zu: hello und commit werden ohne ein Byte getrennt', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    expect(await rawRequest(ben.port, 'POST', DirectWire.pairPath(PairStep.hello)), isNull);
    expect(await findPairable(anna.direct.client, <DirectRoute>[_route(ben)]), isEmpty);
    ben.direct.pairing.open();
    ben.world.advance(config.pairWindow + const Duration(seconds: 1));
    expect(
      await pairWith(client: anna.direct.client, identity: anna.identity, peer: _peer(ben)),
      isNull,
    );
    expect(ben.direct.pairing.candidates, isEmpty);
  });

  test('Fenster schließt zwischen commit und reveal: nichts wird eingetragen', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    final (EphemeralKey eph, PairCommitReply committed) = await _commit(anna, ben);
    ben.direct.pairing.close();
    ben.direct.pairing.open();
    final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
    final Uint8List master = await pairMaster(eph, committed.ephR, th);
    final Uint8List? reply = await anna.direct.client.pairCall(
      _route(ben),
      PairStep.reveal,
      PairReveal(
        attempt: committed.attempt,
        ephI: eph.publicKey,
        card: await sealPairCard(
          identity: anna.identity,
          master: master,
          th: th,
          role: PairRole.initiator,
        ),
      ).encode(),
    );
    expect(reply, isNull);
    expect(ben.direct.pairing.candidates, isEmpty);
  });

  test('Versuch läuft ab: reveal nach der Frist wird abgewiesen', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    final (EphemeralKey eph, PairCommitReply committed) = await _commit(anna, ben);
    ben.world.advance(config.pairAttemptTimeout + const Duration(seconds: 1));
    final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
    final Uint8List master = await pairMaster(eph, committed.ephR, th);
    final Uint8List? reply = await anna.direct.client.pairCall(
      _route(ben),
      PairStep.reveal,
      PairReveal(
        attempt: committed.attempt,
        ephI: eph.publicKey,
        card: await sealPairCard(
          identity: anna.identity,
          master: master,
          th: th,
          role: PairRole.initiator,
        ),
      ).encode(),
    );
    expect(reply, isNull);
  });

  test(
    'falsches Commitment: anderer Schlüssel beim Aufdecken → abgewiesen, Versuch verbraucht',
    () async {
      final (TestDevice anna, TestDevice ben) = await _strangers();
      ben.direct.pairing.open();
      final (EphemeralKey _, PairCommitReply committed) = await _commit(anna, ben);
      // Angreifer hat ephR gesehen und will jetzt einen passenden Schlüssel nachschieben.
      final EphemeralKey other = await EphemeralKey.generate();
      final Uint8List th = pairTranscript(other.publicKey, committed.ephR);
      final Uint8List master = await pairMaster(other, committed.ephR, th);
      final Uint8List body = PairReveal(
        attempt: committed.attempt,
        ephI: other.publicKey,
        card: await sealPairCard(
          identity: anna.identity,
          master: master,
          th: th,
          role: PairRole.initiator,
        ),
      ).encode();
      expect(await anna.direct.client.pairCall(_route(ben), PairStep.reveal, body), isNull);
      expect(ben.direct.pairing.candidates, isEmpty);
    },
  );

  test(
    'fremde Signatur: Karte nennt Annas Schlüssel, signiert hat ein anderer → abgewiesen',
    () async {
      final (TestDevice anna, TestDevice ben) = await _strangers();
      ben.direct.pairing.open();
      final (EphemeralKey eph, PairCommitReply committed) = await _commit(anna, ben);
      final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
      final Uint8List master = await pairMaster(eph, committed.ephR, th);
      final Uint8List card = await sealSigned(
        key: await hkdfSha256(keyMaterial: master, info: utf8Bytes('ss/v1/pair/card')),
        aad: utf8Bytes('ss/v1/pair/card/initiator'),
        body: <String, Object?>{
          'id': anna.id,
          'name': 'Anna',
          'platform': 'linux',
          'publicKey': b64Encode(anna.identity.keyPair.publicKey),
          'th': b64Encode(th),
          'role': 'initiator',
        },
        signer: await DeviceKeyPair.generate(),
      );
      expect(
        await anna.direct.client.pairCall(
          _route(ben),
          PairStep.reveal,
          PairReveal(attempt: committed.attempt, ephI: eph.publicKey, card: card).encode(),
        ),
        isNull,
      );
      expect(ben.direct.pairing.candidates, isEmpty);
    },
  );

  test('Karte für einen anderen Versuch (anderes th) wird abgewiesen', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    final (EphemeralKey eph, PairCommitReply committed) = await _commit(anna, ben);
    final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
    final Uint8List master = await pairMaster(eph, committed.ephR, th);
    final Uint8List card = await sealPairCard(
      identity: anna.identity,
      master: master,
      th: randomBytes(32),
      role: PairRole.initiator,
    );
    expect(
      await anna.direct.client.pairCall(
        _route(ben),
        PairStep.reveal,
        PairReveal(attempt: committed.attempt, ephI: eph.publicKey, card: card).encode(),
      ),
      isNull,
    );
  });

  test('gespiegelte Karte (Rolle R statt I) wird abgewiesen', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    final (EphemeralKey eph, PairCommitReply committed) = await _commit(anna, ben);
    final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
    final Uint8List master = await pairMaster(eph, committed.ephR, th);
    final Uint8List card = await sealPairCard(
      identity: anna.identity,
      master: master,
      th: th,
      role: PairRole.responder,
    );
    expect(
      await anna.direct.client.pairCall(
        _route(ben),
        PairStep.reveal,
        PairReveal(attempt: committed.attempt, ephI: eph.publicKey, card: card).encode(),
      ),
      isNull,
    );
  });

  test('reveal zweimal: der Versuch gilt genau einmal', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    final (EphemeralKey eph, PairCommitReply committed) = await _commit(anna, ben);
    final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
    final Uint8List master = await pairMaster(eph, committed.ephR, th);
    final Uint8List body = PairReveal(
      attempt: committed.attempt,
      ephI: eph.publicKey,
      card: await sealPairCard(
        identity: anna.identity,
        master: master,
        th: th,
        role: PairRole.initiator,
      ),
    ).encode();
    expect(await anna.direct.client.pairCall(_route(ben), PairStep.reveal, body), isNotNull);
    expect(await anna.direct.client.pairCall(_route(ben), PairStep.reveal, body), isNull);
    expect(ben.direct.pairing.candidates, hasLength(1));
  });

  test(
    'je Adresse ein offener Versuch; abgewiesene commits zählen nicht als Fehlversuch',
    () async {
      final (TestDevice anna, TestDevice ben) = await _strangers();
      ben.direct.pairing.open();
      await _commit(anna, ben);
      // Mehr Abweisungen als `directMaxFailures`: zählten sie, wäre die Adresse danach gesperrt.
      for (int i = 0; i < config.directMaxFailures + 2; i++) {
        expect(
          await anna.direct.client.pairCall(
            _route(ben),
            PairStep.commit,
            PairCommit(randomBytes(32)).encode(),
          ),
          isNull,
        );
      }
      expect(await findPairable(anna.direct.client, <DirectRoute>[_route(ben)]), hasLength(1));
    },
  );

  // Braucht weitere Loopback-Adressen (127.0.0.x) → nur unter Linux.
  test('höchstens pairMaxPending offene Versuche über alle Adressen', () async {
    final (TestDevice _, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    Future<RawReply?> commitFrom(String source) => rawRequest(
      ben.port,
      'POST',
      DirectWire.pairPath(PairStep.commit),
      body: PairCommit(randomBytes(32)).encode(),
      source: source,
    );
    for (int i = 0; i < config.pairMaxPending; i++) {
      expect((await commitFrom('127.0.0.${i + 2}'))?.status, 200);
    }
    expect(await commitFrom('127.0.0.${config.pairMaxPending + 2}'), isNull);
    ben.world.advance(config.pairAttemptTimeout + const Duration(seconds: 1));
    ben.direct.pairing.open();
    expect((await commitFrom('127.0.0.${config.pairMaxPending + 2}'))?.status, 200);
  });

  test('beide tippen gleichzeitig: beide Seiten behalten denselben Versuch', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    anna.direct.pairing.open();
    ben.direct.pairing.open();
    final List<PairCandidate?> mine = await Future.wait(<Future<PairCandidate?>>[
      pairWith(client: anna.direct.client, identity: anna.identity, peer: _peer(ben)),
      pairWith(client: ben.direct.client, identity: ben.identity, peer: _peer(anna)),
    ]);
    // Wie `FriendsService.pair`: das eigene Ergebnis jeder Seite eintragen.
    await anna.direct.pairing.add(mine[0]!, anna.direct.pairing.generation);
    await ben.direct.pairing.add(mine[1]!, ben.direct.pairing.generation);
    final PairCandidate atAnna = anna.direct.pairing.candidates.single;
    final PairCandidate atBen = ben.direct.pairing.candidates.single;
    expect(atAnna.words, atBen.words);
    expect(atAnna.master, atBen.master);
  });

  test('schon Freund: erneutes Koppeln wird abgewiesen (erst entfernen)', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    await ben.direct.pairing.friends.add(
      Friend(
        device: TrustedDevice(
          id: anna.id,
          name: 'Anna',
          platform: DevicePlatform.linux,
          publicKey: randomBytes(32),
        ),
        master: randomBytes(32),
        addedAt: ben.world.clock(),
        alwaysAccept: false,
        pairedBy: randomId(),
        devices: const <TrustedDevice>[],
        devicesAt: null,
      ),
    );
    expect(
      await pairWith(client: anna.direct.client, identity: anna.identity, peer: _peer(ben)),
      isNull,
    );
    expect(ben.direct.pairing.candidates, isEmpty);
  });

  test('Seite I: Fenster schließt während des Versuchs → Ergebnis kommt nicht ins neue', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    anna.direct.pairing.open();
    ben.direct.pairing.open();
    final int generation = anna.direct.pairing.generation;
    final PairCandidate? candidate = await pairWith(
      client: anna.direct.client,
      identity: anna.identity,
      peer: _peer(ben),
    );
    anna.direct.pairing.close();
    anna.direct.pairing.open();
    expect(await anna.direct.pairing.add(candidate!, generation), isFalse);
    expect(anna.direct.pairing.candidates, isEmpty);
  });

  test('Bildschirm zu: Ergebnisse und offene Versuche sind weg', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    await pairWith(client: anna.direct.client, identity: anna.identity, peer: _peer(ben));
    expect(ben.direct.pairing.candidates, hasLength(1));
    ben.direct.pairing.close();
    expect(ben.direct.pairing.candidates, isEmpty);
    expect(ben.direct.pairing.isOpen, isFalse);
  });

  test('Gerät der eigenen Gruppe wird nicht als Freund eingetragen', () async {
    final TestWorld world = await TestWorld.start();
    final TestDevice anna = await world.addDevice('Anna', direct: true);
    final TestDevice annaMac = await world.addDevice('Anna Mac', direct: true);
    anna.direct.pairing.open();
    annaMac.direct.pairing.open();
    final PairCandidate? candidate = await pairWith(
      client: anna.direct.client,
      identity: anna.identity,
      peer: _peer(annaMac),
    );
    expect(annaMac.direct.pairing.candidates, isEmpty);
    expect(candidate, isNull);
  });

  test('anderes Gerät antwortet als das getippte → kein Ergebnis', () async {
    final (TestDevice anna, TestDevice ben) = await _strangers();
    ben.direct.pairing.open();
    final PairPeer wrong = PairPeer(route: _route(ben), id: randomId(), name: 'Ben');
    expect(
      await pairWith(client: anna.direct.client, identity: anna.identity, peer: wrong),
      isNull,
    );
  });

  test('X25519: Punkt kleiner Ordnung wird abgewiesen', () async {
    final EphemeralKey eph = await EphemeralKey.generate();
    await expectLater(eph.agree(Uint8List(32)), throwsFormatException);
  });
}
