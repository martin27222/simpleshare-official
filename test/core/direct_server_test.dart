// WHAT: Direkt-Server unter Beschuss (PLAN D26, PROTOCOL §6 „Regeln Server").
// WHY: Roh-Sockets: die Kernforderung lautet „ohne Antwort trennen" – das sieht man nur, wenn man die Bytes auf der Leitung zählt.  Jede Regel 1–7 hat hier mindestens einen Test.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/sync/progress.dart';
import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/direct/wire.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/events.dart';

import '../support/raw_http.dart';
import '../support/world.dart';

void main() {
  late TestWorld world;
  late TestDevice mac; // Empfänger: hier läuft der Server.
  late TestDevice phone; // Sender.
  late TestDevice tablet; // Drittes Gerät der Gruppe.

  setUp(() async {
    world = await TestWorld.start();
    mac = await world.addDevice('Mac', direct: true);
    phone = await world.addDevice('Handy', direct: true);
    tablet = await world.addDevice('Tablet', direct: true);
  });

  Future<Uint8List> sealedHello(TestDevice from, String to, {Uint8List? nonce, Uint8List? key}) =>
      sealJson(
        key: key ?? from.identity.keys.direct,
        aad: Aad.hello,
        json: HelloRequest(
          from: from.id,
          to: to,
          nonce: nonce ?? randomBytes(16),
          port: null,
        ).toJson(),
      );

  /// Gültiges `hello` von [from] an den Mac.  Liefert die Session oder `null` (getrennt).
  Future<String?> hello(TestDevice from, {String source = '127.0.0.1', GroupKeys? keys}) async {
    final Uint8List nonce = randomBytes(16);
    final RawReply? reply = await rawRequest(
      mac.port,
      'POST',
      '/v1/hello',
      body: await sealedHello(from, mac.id, nonce: nonce, key: keys?.direct),
      source: source,
    );
    if (reply == null) {
      return null;
    }
    expect(reply.status, 200);
    final SignedEnvelope envelope = await openSigned(
      key: (keys ?? from.identity.keys).direct,
      aad: Aad.helloOk,
      sealed: reply.body,
    );
    final HelloReply answer = HelloReply.fromJson(envelope.body);
    expect(await envelope.isSignedBy(mac.identity.keyPair.publicKey), isTrue);
    expect(answer.from, mac.id);
    expect(answer.to, from.id);
    expect(answer.nonce, nonce);
    return answer.session;
  }

  Future<RawReply?> call(
    String method,
    String path,
    String? session, {
    List<int> body = const <int>[],
    String source = '127.0.0.1',
  }) => rawRequest(
    mac.port,
    method,
    path,
    headers: <String, String>{DirectWire.sessionHeader: ?session},
    body: body,
    source: source,
  );

  Future<RawReply?> putManifest(TestItem item, String? session) =>
      call('PUT', DirectWire.manifestPath(item.id), session, body: item.sealedManifest);

  Future<RawReply?> putChunk(TestItem item, int i, String? session, {List<int>? body}) =>
      call('PUT', DirectWire.chunkPath(item.id, i), session, body: body ?? item.chunks[i]);

  DirectRoute routeTo(TestDevice device) =>
      DirectRoute(ip: '127.0.0.1', port: device.port, kind: AddressKind.lan);

  Peer peer(TestDevice device) => groupPeer(device);

  group('Regel 1: nur private Adressen', () {
    test('Verbindung von einer nicht erlaubten Adresse wird sofort getrennt', () async {
      // Loopback ist im Betrieb nicht erlaubt → hier das Beispiel für „nicht privat".
      await mac.stopServer();
      await mac.startServer(policy: const PeerPolicy(allowLoopback: false));
      expect(await hello(phone), isNull);
    });
  });

  group('Bindung: der Port ist nur an den genannten Adressen offen (PLAN R11)', () {
    Future<bool> portOpen(String ip) async {
      try {
        (await Socket.connect(ip, mac.port, timeout: const Duration(seconds: 2))).destroy();
        return true;
      } on SocketException {
        return false;
      }
    }

    test('mehrere Adressen teilen sich einen Port; andere Adressen bleiben zu', () async {
      await mac.stopServer();
      await mac.startServer(bind: const <String>['127.0.0.5', '127.0.0.6']);
      expect(await portOpen('127.0.0.5'), isTrue);
      expect(await portOpen('127.0.0.6'), isTrue);
      expect(await portOpen('127.0.0.1'), isFalse);
    });

    test('ohne Adresse gibt es keinen Server', () async {
      await mac.stopServer();
      expect(() => mac.startServer(bind: const <String>[]), throwsArgumentError);
    });

    test('nach dem Schließen sind alle Adressen zu', () async {
      await mac.stopServer();
      await mac.startServer(bind: const <String>['127.0.0.5', '127.0.0.6']);
      final int port = mac.port;
      await mac.stopServer();
      for (final String ip in const <String>['127.0.0.5', '127.0.0.6']) {
        await expectLater(Socket.connect(ip, port), throwsA(isA<SocketException>()));
      }
    });
  });

  group('Regel 2: wer nicht zur Gruppe gehört, bekommt kein Byte Antwort', () {
    test('Müll, fremde Pfade, fremde Methoden', () async {
      final List<List<int>> probes = <List<int>>[
        ascii.encode('GET / HTTP/1.1\r\nhost: x\r\n\r\n'),
        ascii.encode('GET /v1/hello HTTP/1.1\r\nhost: x\r\n\r\n'),
        ascii.encode('GET /favicon.ico HTTP/1.1\r\nhost: x\r\n\r\n'),
        ascii.encode('OPTIONS * HTTP/1.1\r\nhost: x\r\n\r\n'),
        ascii.encode('POST /v1/hello?x=1 HTTP/1.1\r\nhost: x\r\ncontent-length: 0\r\n\r\n'),
        ascii.encode('GET /v1/items/../../etc/passwd HTTP/1.1\r\nhost: x\r\n\r\n'),
        ascii.encode('nicht einmal HTTP\r\n\r\n'),
        randomBytes(300),
        <int>[0x16, 0x03, 0x01, 0x02, 0x00, 0x01, 0x00, 0x01, 0xfc, 0x03, 0x03], // TLS-Beginn
      ];
      for (final List<int> probe in probes) {
        expect(await rawSend(mac.port, probe, source: '127.0.0.9'), isEmpty);
      }
    });

    test('hello mit falschem Schlüssel', () async {
      final Uint8List sealed = await sealedHello(phone, mac.id, key: randomBytes(32));
      expect(await rawRequest(mac.port, 'POST', '/v1/hello', body: sealed), isNull);
    });

    test('hello ohne Länge (chunked) oder größer als erlaubt wird nicht gelesen', () async {
      expect(
        await rawSend(
          mac.port,
          ascii.encode(
            'POST /v1/hello HTTP/1.1\r\nhost: x\r\ntransfer-encoding: chunked\r\n\r\n5\r\nhallo\r\n0\r\n\r\n',
          ),
        ),
        isEmpty,
      );
      expect(
        await rawRequest(
          mac.port,
          'POST',
          '/v1/hello',
          body: Uint8List(config.directMaxHelloBytes + 1),
        ),
        isNull,
      );
    });

    test('hello an ein anderes Gerät oder von einem unbekannten Gerät', () async {
      expect(
        await rawRequest(mac.port, 'POST', '/v1/hello', body: await sealedHello(phone, tablet.id)),
        isNull,
      );
      final TestDevice stranger = await world.addDevice('Fremd', trusted: false);
      expect(
        await rawRequest(mac.port, 'POST', '/v1/hello', body: await sealedHello(stranger, mac.id)),
        isNull,
      );
    });

    test('ein Gerät kann nicht mit sich selbst sprechen', () async {
      expect(
        await rawRequest(mac.port, 'POST', '/v1/hello', body: await sealedHello(mac, mac.id)),
        isNull,
      );
    });

    test('Antwort auf ein gültiges hello ist signiert und nennt die Nonce', () async {
      expect(await hello(phone), hasLength(32));
    });

    test('Client lehnt ein Gerät ab, das sich als anderes ausgibt', () async {
      // Unter der Adresse des Mac antwortet der Mac – gesucht wird aber das Tablet.
      expect(await phone.direct.client.hello(routeTo(mac), peer(tablet)), isNull);
      expect(await phone.direct.client.hello(routeTo(mac), peer(mac)), isNotNull);
    });
  });

  group('Regel 3: Session', () {
    test('Aufruf ohne oder mit erfundener Session wird getrennt', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      expect(await putManifest(item, null), isNull);
      expect(await putManifest(item, hexEncode(randomBytes(16))), isNull);
    });

    test('Session gilt nur für die Adresse des hello', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      final String session = (await hello(phone))!;
      expect(
        await call(
          'PUT',
          DirectWire.manifestPath(item.id),
          session,
          body: item.sealedManifest,
          source: '127.0.0.2',
        ),
        isNull,
      );
      expect((await putManifest(item, session))!.status, 204);
    });

    test('Session läuft nach 10 min ohne Aktivität ab', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      final String session = (await hello(phone))!;
      world.advance(config.directSessionIdle + const Duration(seconds: 1));
      expect(await putManifest(item, session), isNull);
    });
  });

  group('Regel 4: erst ein gültiges Manifest', () {
    late String session;
    setUp(() async => session = (await hello(phone))!);

    test('Stand oder commit mit Körper → getrennt, Session beendet', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      expect((await putManifest(item, session))!.status, 204);
      expect(
        await call('GET', DirectWire.itemPath(item.id), session, body: <int>[1, 2, 3]),
        isNull,
      );
      final String second = (await hello(phone))!;
      expect((await putManifest(item, second))!.status, 204);
      expect(
        await call('POST', DirectWire.commitPath(item.id), second, body: <int>[1, 2, 3]),
        isNull,
      );
      expect(await call('GET', DirectWire.itemPath(item.id), second), isNull);
    });

    test('Chunk, Stand oder commit ohne Manifest → getrennt, Session beendet', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      expect(await putChunk(item, 0, session), isNull);
      // Die Session ist jetzt weg: auch ein gültiges Manifest wird nicht mehr angenommen.
      expect(await putManifest(item, session), isNull);
      expect(await mac.store.inbox(), isEmpty);
    });

    test('Manifest eines anderen Absenders als der Session', () async {
      final TestItem foreign = await TestItem.build(tablet, <TestDevice>[mac], randomBytes(10));
      expect(await putManifest(foreign, session), isNull);
    });

    test('Manifest mit gefälschter Signatur', () async {
      final TestItem forged = await TestItem.build(
        phone,
        <TestDevice>[mac],
        randomBytes(10),
        signer: tablet,
      );
      expect(await putManifest(forged, session), isNull);
    });

    test('Manifest, das nicht an dieses Gerät gerichtet ist', () async {
      final TestItem other = await TestItem.build(phone, <TestDevice>[tablet], randomBytes(10));
      expect(await putManifest(other, session), isNull);
    });

    test('Manifest unter fremder Element-ID oder verändert', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      expect(
        await call('PUT', DirectWire.manifestPath(randomId()), session, body: item.sealedManifest),
        isNull,
      );
      final String again = (await hello(phone))!;
      final Uint8List flipped = Uint8List.fromList(item.sealedManifest)..[40] ^= 1;
      expect(await call('PUT', DirectWire.manifestPath(item.id), again, body: flipped), isNull);
    });

    test('Manifest größer als erlaubt wird nicht gelesen', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      expect(
        await call(
          'PUT',
          DirectWire.manifestPath(item.id),
          session,
          body: Uint8List(config.maxMetaBytes + 1),
        ),
        isNull,
      );
    });

    test('Absender inzwischen nicht mehr vertraut → Manifest wird abgelehnt', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      // WHY direkt im Speicher: P1a kennt noch keinen Weg, ein vertrautes Gerät zu entfernen;
      // geprüft wird, dass der Server die Vertrauensliste bei jeder Anfrage neu liest.
      final TrustState trust = (await mac.store.trust())!;
      await mac.store.saveTrust(
        TrustState(
          devices: <String, TrustedDevice>{...trust.devices}..remove(phone.id),
          blocked: trust.blocked,
          announced: trust.announced,
        ),
      );
      expect(await putManifest(item, session), isNull);
      expect(await hello(phone), isNull);
    });

    test('schon verworfenes oder zu altes Element → 409, nichts wird gespeichert', () async {
      final TestItem seen = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      await mac.store.markSeen(seen.id, world.clock(), receivedAt: null);
      expect((await putManifest(seen, session))!.status, 409);
      final TestItem old = await TestItem.build(
        phone,
        <TestDevice>[mac],
        randomBytes(10),
        createdAt: world.clock().subtract(const Duration(days: 9)),
      );
      expect((await putManifest(old, session))!.status, 409);
      expect(await mac.store.inbox(), isEmpty);
    });

    test('an alle: im Hintergrund abgelehnt (D11), im Vordergrund angenommen', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac, tablet], randomBytes(10));
      expect((await putManifest(item, session))!.status, 409);
      mac.direct.conditions = (foreground: true, askAbove: null, friendMaxBytes: 1 << 40);
      expect((await putManifest(item, session))!.status, 204);
    });
  });

  group('Regel 5: Chunks', () {
    late String session;
    late TestItem item;
    late Uint8List data;
    setUp(() async {
      data = randomBytes(2 * testChunkBytes + 50);
      item = await TestItem.build(phone, <TestDevice>[mac], data);
      session = (await hello(phone))!;
      expect((await putManifest(item, session))!.status, 204);
    });

    test('Nummer außerhalb des Manifests', () async {
      expect(await putChunk(item, 3, session, body: item.chunks[0]), isNull);
    });

    test('falsche Länge: zu kurz, zu lang', () async {
      expect(await putChunk(item, 0, session, body: item.chunks[0].sublist(1)), isNull);
      final String again = (await hello(phone))!;
      await putManifest(item, again);
      expect(await putChunk(item, 2, again, body: Uint8List(testChunkBytes + 28)), isNull);
    });

    test(
      'unechter Chunk → getrennt und Session beendet; gute Chunks und Element bleiben',
      () async {
        expect((await putChunk(item, 0, session))!.status, 204);
        final Uint8List garbage = Uint8List.fromList(item.chunks[1])..[20] ^= 1;
        expect(await putChunk(item, 1, session, body: garbage), isNull);
        expect(await putChunk(item, 1, session), isNull, reason: 'Session ist beendet');

        final InboxEntry entry = (await mac.store.inboxEntry(item.id))!;
        expect(entry.doneChunks, <int>{0});
        expect(await mac.store.seen(), isNot(contains(item.id)));
        expect(mac.eventsOf<IncomingRejected>(), isEmpty);

        // Der ehrliche Sender setzt mit neuer Session fort.
        final String again = (await hello(phone))!;
        expect((await putManifest(item, again))!.status, 204);
        final RawReply state = (await call('GET', DirectWire.itemPath(item.id), again))!;
        expect(ItemStateBody.decode(state.body, 3), <int>{0});
      },
    );

    test('vertauschter Chunk (richtige Länge, falsche Stelle)', () async {
      expect(await putChunk(item, 0, session, body: item.chunks[1]), isNull);
    });

    test('commit, bevor alles da ist → 409', () async {
      expect((await putChunk(item, 0, session))!.status, 204);
      expect((await call('POST', DirectWire.commitPath(item.id), session))!.status, 409);
    });

    test('alle Chunks + commit → Bestätigung, Daten vollständig, Ereignis', () async {
      for (int i = 0; i < 3; i++) {
        expect((await putChunk(item, i, session))!.status, 204);
      }
      final RawReply committed = (await call('POST', DirectWire.commitPath(item.id), session))!;
      expect(committed.status, 200);
      final SignedEnvelope ack = await openSigned(
        key: phone.identity.keys.meta,
        aad: Aad.ack(item.id, mac.id),
        sealed: committed.body,
      );
      expect(await ack.isSignedBy(mac.identity.keyPair.publicKey), isTrue);
      expect(await mac.received(item.id), data);
      await Future<void>.delayed(Duration.zero);
      expect(mac.eventsOf<ItemReceived>().single.entry.itemId, item.id);
    });

    test('Prüfsumme über alles passt nicht → verworfen, nie bestätigt', () async {
      // Chunks echt verschlüsselt, aber das Manifest nennt eine andere Prüfsumme.
      final TestItem other = await TestItem.build(phone, <TestDevice>[mac], randomBytes(40));
      final Manifest lying = Manifest.fromJson(<String, Object?>{
        ...other.manifest.toJson(),
        'sha256': b64Encode(randomBytes(32)),
      });
      final Uint8List sealed = await sealSigned(
        key: phone.identity.keys.meta,
        aad: Aad.manifest(lying.itemId),
        body: lying.toJson(),
        signer: phone.identity.keyPair,
      );
      await call('PUT', DirectWire.manifestPath(lying.itemId), session, body: sealed);
      await call('PUT', DirectWire.chunkPath(lying.itemId, 0), session, body: other.chunks[0]);
      expect((await call('POST', DirectWire.commitPath(lying.itemId), session))!.status, 409);
      expect(await mac.store.seen(), contains(lying.itemId));
      expect(await mac.store.inboxEntry(lying.itemId), isNull);
    });
  });

  group('Dateiname bestimmt nie den Speicherort (D26)', () {
    test('Name mit Pfad landet nur als Text im Manifest', () async {
      final TestItem item = await TestItem.build(
        phone,
        <TestDevice>[mac],
        randomBytes(10),
        name: '../../../../tmp/boese.sh',
      );
      final String session = (await hello(phone))!;
      await putManifest(item, session);
      await putChunk(item, 0, session);
      await call('POST', DirectWire.commitPath(item.id), session);
      final List<String> written = mac.store.root
          .listSync(recursive: true)
          .whereType<File>()
          .map((File f) => f.path)
          .toList();
      expect(written, contains(mac.store.inboxDataFile(item.id).path));
      expect(written.where((String p) => p.contains('boese')), isEmpty);
      expect(written.every((String p) => p.startsWith(mac.store.root.path)), isTrue);
    });
  });

  group('Regel 7: Grenzen', () {
    test('zu viele Fehlversuche → Adresse gesperrt, andere Adressen nicht', () async {
      const String attacker = '127.0.0.7';
      for (int i = 0; i < config.directMaxFailures; i++) {
        expect(
          await rawSend(mac.port, ascii.encode('GET / HTTP/1.1\r\n\r\n'), source: attacker),
          isEmpty,
        );
      }
      // Jetzt bekommt selbst ein gültiges hello von dort keine Antwort mehr …
      expect(await hello(phone, source: attacker), isNull);
      // … von einer anderen Adresse schon.
      expect(await hello(phone), isNotNull);
      // Nach Ablauf des Zeitraums ist die Sperre weg.
      world.advance(config.directFailureWindow + const Duration(seconds: 1));
      expect(await hello(phone, source: attacker), isNotNull);
    });

    test('hello an ein anderes Gerät der Gruppe zählt nicht als Fehlversuch (Scan)', () async {
      for (int i = 0; i < config.directMaxFailures + 5; i++) {
        await rawRequest(mac.port, 'POST', '/v1/hello', body: await sealedHello(phone, tablet.id));
      }
      expect(await hello(phone), isNotNull);
    });

    test('mehr Verbindungen als erlaubt werden sofort getrennt', () async {
      final List<Socket> idle = <Socket>[
        for (int i = 0; i < config.directMaxConnections; i++)
          await Socket.connect('127.0.0.1', mac.port),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await hello(phone), isNull);
      for (final Socket socket in idle) {
        socket.destroy();
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await hello(phone), isNotNull);
    });

    test('riesiger Kopf oder „Expect: 100-continue" eines Fremden: kein Byte Antwort', () async {
      final List<int> hugeHead = ascii.encode(
        'POST /v1/hello HTTP/1.1\r\nhost: x\r\nx-a: ${'a' * (2 * 1024 * 1024)}\r\n\r\n',
      );
      expect(await rawSend(mac.port, hugeHead, source: '127.0.0.8'), isEmpty);
      final List<int> expectContinue = ascii.encode(
        'POST /v1/hello HTTP/1.1\r\nhost: x\r\nexpect: 100-continue\r\n'
        'content-length: 10\r\n\r\n0123456789',
      );
      expect(await rawSend(mac.port, expectContinue, source: '127.0.0.9'), isEmpty);
    });

    test('mitgeschnittenes hello, von vielen Adressen wiederholt, verdrängt keine laufende '
        'Übertragung', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[
        mac,
      ], randomBytes(2 * testChunkBytes));
      final String session = (await hello(phone))!;
      expect((await putManifest(item, session))!.status, 204);
      // Ein Mitleser kennt den Gruppenschlüssel nicht, kann aber ein echtes hello wiederholen.
      final Uint8List recorded = await sealedHello(phone, mac.id);
      world.advance(const Duration(seconds: 1));
      for (int i = 0; i < config.directMaxSessions + config.directSessionsPerPeer; i++) {
        final RawReply? reply = await rawRequest(
          mac.port,
          'POST',
          '/v1/hello',
          body: recorded,
          source: '127.0.1.${1 + i ~/ config.directSessionsPerPeer}',
        );
        expect(reply?.status, 200);
      }
      expect((await putChunk(item, 0, session))!.status, 204);
    });

    test('je Gerät und Adresse nur wenige Sessions: die älteste fällt heraus', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
      final String first = (await hello(phone))!;
      for (int i = 0; i < config.directSessionsPerPeer; i++) {
        world.advance(const Duration(seconds: 1));
        await hello(phone);
      }
      expect(await putManifest(item, first), isNull);
    });

    test(
      'Freund: Sessions weichen vor eigenen Geräten, je Adresse begrenzt (Fable F5, Nacharbeit 6)',
      () async {
        final TestDevice friend = await (await TestWorld.start()).addDevice('Freund');
        await befriend(mac, friend);
        final GroupKeys keys = (await friend.peers.friend(mac.id))!.keys;
        final TestItem item = await TestItem.build(
          friend,
          <TestDevice>[mac],
          randomBytes(10),
          keys: keys,
        );
        final TestItem own = await TestItem.build(phone, <TestDevice>[mac], randomBytes(10));
        final String group = (await hello(phone))!;
        world.advance(const Duration(seconds: 1));
        final String atHome = (await hello(friend, keys: keys, source: '127.0.2.1'))!;
        Future<int?> manifest(TestItem it, String session, String source) async => (await call(
          'PUT',
          DirectWire.manifestPath(it.id),
          session,
          body: it.sealedManifest,
          source: source,
        ))?.status;
        expect(await manifest(item, atHome, '127.0.2.1'), 204);
        // Wiederholtes hello von anderen Adressen: verdrängt den laufenden Freund erst, wenn
        // insgesamt voll ist, und nie das eigene Gerät.
        for (int i = 0; i < config.directMaxSessions; i++) {
          world.advance(const Duration(seconds: 1));
          await hello(
            friend,
            keys: keys,
            source: '127.0.3.${1 + i ~/ config.directSessionsPerPeer}',
          );
        }
        expect(await manifest(own, group, '127.0.0.1'), 204, reason: 'eigenes Gerät bleibt');
        expect(
          (await call('GET', DirectWire.itemPath(item.id), atHome, source: '127.0.2.1'))?.status,
          200,
          reason: 'Freund mit Element bleibt',
        );
      },
      skip: Platform.isLinux ? false : 'braucht weitere Loopback-Adressen (nur Linux)',
    );
  });

  group('Client und Server zusammen', () {
    Future<DirectResult> send(TestItem item) => phone.direct.client.send(
      route: routeTo(mac),
      peer: peer(mac),
      manifest: item.manifest,
      sealedManifest: item.sealedManifest,
      sealedChunk: (int i) async => item.chunks[i],
      onBytes: ignoreBytes,
      stop: () => false,
      switchRoute: () => false,
      sealedCancel: () async => throw StateError('kein Abbruch erwartet'),
    );

    test(
      'senden → Bestätigung; erneut senden liefert sie wieder, auch nach dem Speichern',
      () async {
        final Uint8List data = randomBytes(3 * testChunkBytes);
        final TestItem item = await TestItem.build(phone, <TestDevice>[mac], data);
        expect(await send(item), isA<DirectDelivered>());
        expect(await mac.received(item.id), data);
        expect(await send(item), isA<DirectDelivered>());
        await mac.engine.consume(item.id);
        expect(await send(item), isA<DirectDelivered>());
        await Future<void>.delayed(Duration.zero);
        expect(mac.eventsOf<ItemReceived>(), hasLength(1));
        expect((await mac.store.history()).length, 1);
      },
    );

    test('leeres Element', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], const <int>[]);
      expect(await send(item), isA<DirectDelivered>());
      expect(await mac.received(item.id), isEmpty);
    });

    test('Empfänger lehnt ab → DirectRefused; Port zu → DirectFailed', () async {
      final TestItem toAll = await TestItem.build(phone, <TestDevice>[mac, tablet], randomBytes(5));
      expect(await send(toAll), isA<DirectRefused>());
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(5));
      final DirectRoute route = routeTo(mac);
      await mac.stopServer();
      expect(
        await phone.direct.client.send(
          route: route,
          peer: peer(mac),
          manifest: item.manifest,
          sealedManifest: item.sealedManifest,
          sealedChunk: (int i) async => item.chunks[i],
          onBytes: ignoreBytes,
          stop: () => false,
          switchRoute: () => false,
          sealedCancel: () async => throw StateError('kein Abbruch erwartet'),
        ),
        isA<DirectFailed>().having(
          (DirectFailed f) => f.fault,
          'fault',
          const DirectFault(step: DirectStep.hello, problem: DirectProblem.noAnswer),
        ),
      );
    });

    test('Client spricht nie eine öffentliche Adresse an', () async {
      final TestItem item = await TestItem.build(phone, <TestDevice>[mac], randomBytes(5));
      final DirectResult result = await phone.direct.client.send(
        route: const DirectRoute(ip: '93.184.216.34', port: 80, kind: AddressKind.lan),
        peer: peer(mac),
        manifest: item.manifest,
        sealedManifest: item.sealedManifest,
        sealedChunk: (int i) async => item.chunks[i],
        onBytes: ignoreBytes,
        stop: () => false,
        switchRoute: () => false,
        sealedCancel: () async => throw StateError('kein Abbruch erwartet'),
      );
      expect(result, isA<DirectFailed>());
    });
  });
}
