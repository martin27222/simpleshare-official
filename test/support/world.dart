// WHAT: Testwelt: ein WebDAV-Server und mehrere fertig gekoppelte Geräte mit gemeinsamer, stellbarer Uhr.
// WHY: die Sync-Tests sollen Abläufe prüfen, nicht jedes Mal Einrichtung und teure Schlüsselableitung wiederholen (die prüft `group_test.dart`).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/server.dart';
import 'package:simpleshare/core/discovery/discovery.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/pair_window.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/device_registry.dart';
import 'package:simpleshare/core/group/group_setup.dart';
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

import 'fake_webdav.dart';
import 'harness.dart';

/// Kleine Chunks, damit Tests mit mehreren Chunks keine Megabytes brauchen.
const int testChunkBytes = 1024;

/// Zwei Instanzen auf einem Rechner sprechen über 127.0.0.1 (im Betrieb nicht erlaubt).
const PeerPolicy testPolicy = PeerPolicy(allowLoopback: true);

/// Der Direktweg eines Testgeräts: echter Server und echter Client auf 127.0.0.1.
/// Fristen der Tests: Dateien leben so lange wie vor der Einstellung (7 Tage).
/// WHY: bestehende Tests rechnen mit langer Liegezeit; Kurzfristen testen eigene Fälle.
const SendTtls testTtls = (
  clipboard: Duration(seconds: config.clipboardTtlDefaultSeconds),
  item: config.itemMaxAge,
  uploadWait: Duration(seconds: config.uploadWaitDefaultSeconds),
);

class TestDirect {
  TestDirect(this.client, this.reachability);

  final DirectClient client;
  final Reachability reachability;
  late final Discovery discovery;
  DirectServer? server;

  /// Fenster „Freund hinzufügen“ dieses Geräts (PLAN D45).
  late final PairWindow pairing;

  /// Was die Plattform dem Server über den Gerätezustand meldet (PLAN D9, D11).
  ReceiveConditions conditions = (foreground: false, askAbove: null, friendMaxBytes: 1 << 40);
}

/// Ein Mitglied der Gruppe: Identität und lokaler Speicher – noch ohne laufenden Sync.
/// WHY eigener Typ: Tests der App-Schicht bauen darauf ihren eigenen Knoten (`AppNode`).
class Member {
  Member(this.identity, this.store);

  final Identity identity;
  final LocalStore store;
}

class TestDevice implements Member {
  TestDevice(this.world, this.identity, this.store, this.dav, this.engine, this._direct) {
    engine.events.listen(events.add);
  }

  final TestWorld world;
  @override
  final Identity identity;
  @override
  final LocalStore store;
  final ServerFiles dav;
  final SyncEngine engine;
  final TestDirect? _direct;

  /// Freunde dieses Geräts (PLAN D45).  Koppeln ohne Kopplung: [befriend].
  FriendBook get friends => engine.peers.friends;
  Peers get peers => engine.peers;
  final List<SyncEvent> events = <SyncEvent>[];

  String get id => identity.deviceId;

  TestDirect get direct => _direct ?? (throw StateError('Gerät ohne Direktweg'));

  int get port => direct.server!.port;

  /// Öffnet den Empfangs-Port dieses Geräts (PLAN D27).
  /// [bind] abweichend = das Gerät „wohnt" unter anderen Adressen (z. B. 127.0.0.5).
  Future<void> startServer({
    PeerPolicy policy = testPolicy,
    List<String> bind = const <String>['127.0.0.1'],
  }) async {
    direct.server = await DirectServer.start(
      identity: identity,
      store: store,
      inbox: engine.inbox,
      policy: policy,
      conditions: () => direct.conditions,
      onHello: direct.discovery.onHello,
      bindAddresses: bind.map(InternetAddress.new).toList(),
      port: 0,
      clock: world.clock,
      transfers: engine.transfers,
      pairing: direct.pairing,
      peers: peers,
    );
  }

  Future<void> stopServer() async {
    await direct.server?.close();
    direct.server = null;
  }

  /// Trägt [other] mit Adresse und Port als bekannt ein und prüft per `hello`.
  /// [port] abweichend vom echten Port = z. B. ein Zwischenstück, das die Verbindung kappt.
  Future<void> learn(TestDevice other, {int? port}) async {
    final KnownAddresses known = await direct.discovery.known();
    await store.saveAddresses(
      known
          .withDevice(
            other.id,
            DeviceAddresses(
              port: port ?? other.port,
              fixed: const <String>['127.0.0.1'],
              tailnet: null,
              lan: const <String>[],
              presenceAt: null,
              confirmedAt: <String, DateTime>{},
            ),
          )
          .toJson(),
    );
    await direct.discovery.probeKnown();
    await world.settleDiscovery();
  }

  Future<SyncReport> sync({
    bool foreground = false,
    int? askAbove,
    int webdavMax = config.webdavMaxBytesDefault,
  }) async {
    final SyncReport report = await engine.run(
      foreground: foreground,
      askAbove: askAbove,
      webdavMax: webdavMax,
      ttls: testTtls,
    );
    // Ereignisse werden zeitversetzt zugestellt → einmal durchlaufen lassen.
    await Future<void>.delayed(Duration.zero);
    return report;
  }

  Future<String> sendFile(
    List<int> bytes, {
    required List<TestDevice>? to,
    String name = 'datei.bin',
    String mime = 'application/octet-stream',
    String? batchId,
  }) => enqueueFile(
    store,
    data: Stream<List<int>>.value(bytes),
    name: name,
    mime: mime,
    batchId: batchId,
    target: to == null ? const SendToAll() : SendToDevices(to.map((TestDevice d) => d.id).toList()),
    clock: world.clock,
  );

  Future<String> sendText(String text) => enqueueText(store, text, clock: world.clock);

  List<T> eventsOf<T extends SyncEvent>() => events.whereType<T>().toList();

  /// Inhalt eines empfangenen Elements.
  Future<Uint8List> received(String itemId) => store.inboxDataFile(itemId).readAsBytes();
}

class TestWorld {
  TestWorld._(this.server, this.baseUrl, this._closeServer, {this.localData});

  /// Mit Test-Nachbau (stellbare Uhr, Fehler-Einspeisung).
  /// [now] = Startzeit der Uhr.  WHY: neben einer Welt mit Systemuhr ([local]) muss die Uhr
  /// ungefähr stimmen, sonst lehnt der Empfänger das Manifest als zu alt ab.
  static Future<TestWorld> start({DateTime? now}) async {
    final FakeWebDav fake = await FakeWebDav.start(now: now);
    final TestWorld world = TestWorld._(fake, fake.baseUrl, fake.close);
    addTearDown(world.close);
    for (final String dir in ServerPaths.setupDirs) {
      fake.plant('$dir/.keep', const <int>[]);
      fake.remove('$dir/.keep');
    }
    return world;
  }

  /// Server = lokaler Ordner (Gerät ohne Konto, Plan F_freunde E1).  Uhr = Systemuhr.
  static Future<TestWorld> local() async {
    final Directory dir = await tempDir();
    final TestWorld world = TestWorld._(
      null,
      WebDavAccount.local().baseUrl,
      () async {},
      localData: dir,
    );
    addTearDown(world.close);
    final ServerFiles dav = await world.openServer();
    for (final String d in ServerPaths.setupDirs) {
      await dav.mkcol(d);
    }
    return world;
  }

  /// Gegen einen fremden Server (wsgidav).  Uhr = Systemuhr.
  static Future<TestWorld> onServer(Uri baseUrl, Future<void> Function() close) async {
    final TestWorld world = TestWorld._(null, baseUrl, close);
    addTearDown(world.close);
    final ServerFiles dav = await world.openServer();
    for (final String dir in ServerPaths.setupDirs) {
      await dav.mkcol(dir);
    }
    dav.close();
    return world;
  }

  final FakeWebDav? server;
  final Uri baseUrl;

  /// Nur bei [TestWorld.local]: Datenordner, dessen Server-Ordner alle Geräte teilen.
  final Directory? localData;

  /// Zugang aller Geräte dieser Welt.
  WebDavAccount get account => localData == null
      ? WebDavAccount(baseUrl: baseUrl, user: 'user', password: 'pass')
      : WebDavAccount.local();

  /// Server dieser Welt, wie ihn ein Gerät öffnet.
  Future<ServerFiles> openServer() async => switch (localData) {
    null => openDav(account),
    final Directory dir => await openGroupServer(account, dataDir: dir, clock: clock),
  };
  final Future<void> Function() _closeServer;
  final Uint8List master = randomBytes(32);
  final List<TestDevice> devices = <TestDevice>[];

  /// Stillstand-Grenze der Direkt-Clients; vor [addDevice] setzen.  WHY: Tests warten nie 10 s.
  Duration directStall = config.directStall;

  /// Alle Mitglieder in der Reihenfolge des Beitritts (das erste lässt die anderen zu).
  final List<Member> members = <Member>[];

  FakeWebDav get fake => server ?? (throw StateError('Nur mit Test-Nachbau verfügbar'));

  DateTime clock() => server?.now ?? DateTime.now().toUtc();

  void advance(Duration by) => fake.advance(by);

  Future<void> close() async {
    for (final TestDevice device in devices) {
      await device.engine.dispose();
      device.dav.close();
      device._direct?.client.close();
      await device._direct?.server?.close();
    }
    await _closeServer();
  }

  /// Neue Identität mit dem Gruppenschlüssel dieser Welt (noch nirgends eingetragen).
  Future<Identity> newIdentity(
    String name, {
    DevicePlatform platform = DevicePlatform.linux,
  }) async => Identity.create(
    deviceId: randomId(),
    name: name,
    platform: platform,
    createdAt: clock(),
    keyPair: await DeviceKeyPair.generate(),
    master: master,
    account: account,
  );

  /// Nimmt ein Mitglied auf.  [trusted] = fertig gekoppelt: vom ersten Mitglied zugelassen,
  /// alle kennen einander.  Sonst liegt nur sein unbestätigter Eintrag auf dem Server.
  Future<Member> addMember(
    String name, {
    bool trusted = true,
    DevicePlatform platform = DevicePlatform.linux,
  }) async {
    final Identity identity = await newIdentity(name, platform: platform);
    final LocalStore store = await tempStore();
    final ServerFiles dav = await openServer();
    final Identity approver = members.isEmpty ? identity : members.first.identity;
    DeviceRecord record = identity.unapprovedRecord();
    if (trusted) {
      record = record.withApproval(
        approvedBy: approver.deviceId,
        approvalSig: await approver.keyPair.sign(approvalMessage(record.id, record.publicKey)),
      );
    }
    await dav.put(
      ServerPaths.deviceFile(record.id),
      await DeviceRegistry.sealRecord(record, identity.keys.meta),
    );
    dav.close();
    final Map<String, TrustedDevice> known = <String, TrustedDevice>{
      for (final Member m in members)
        m.identity.deviceId: TrustedDevice.fromRecord(m.identity.unapprovedRecord()),
    };
    await store.saveTrust(
      TrustState(
        devices: <String, TrustedDevice>{...known, record.id: TrustedDevice.fromRecord(record)},
        blocked: <String>{},
        announced: <String>{},
      ),
    );
    if (trusted) {
      for (final Member other in members) {
        final TrustState trust = (await other.store.trust())!;
        await other.store.saveTrust(
          TrustState(
            devices: <String, TrustedDevice>{
              ...trust.devices,
              record.id: TrustedDevice.fromRecord(record),
            },
            blocked: trust.blocked,
            announced: trust.announced,
          ),
        );
      }
    }
    final Member member = Member(identity, store);
    members.add(member);
    return member;
  }

  /// Fügt ein Gerät mit laufendem Sync hinzu (Aufnahme wie [addMember]).
  /// [direct] = mit Direktweg (Client, Finden, laufender Empfangs-Port).
  Future<TestDevice> addDevice(String name, {bool trusted = true, bool direct = false}) async {
    final Member member = await addMember(name, trusted: trusted);
    final Identity identity = member.identity;
    final LocalStore store = member.store;
    final ServerFiles dav = await openServer();
    final Peers peers = Peers(
      identity: identity,
      store: store,
      friends: FriendBook(MemorySecretStore()),
    );
    late final TestDevice device;
    final Reachability reachability = Reachability(clock: clock);
    final TestDirect? path = direct
        ? TestDirect(
            DirectClient(
              identity: identity,
              policy: testPolicy,
              ownPort: () => device.direct.server?.port,
              stall: directStall,
            ),
            reachability,
          )
        : null;
    device = TestDevice(
      this,
      identity,
      store,
      dav,
      SyncEngine(
        identity: identity,
        store: store,
        dav: dav,
        peers: peers,
        direct: path == null ? null : (client: path.client, facts: reachability),
        clock: clock,
        chunkBytes: server == null ? 8 * 1024 * 1024 : testChunkBytes,
        // WHY: Wiederholungsrunden ohne echte Wartezeit (Fristen nie mit echter Zeit testen).
        pause: (Duration _) async {},
      ),
      path,
    );
    devices.add(device);
    members[members.indexOf(member)] = device;
    if (path != null) {
      path.discovery = Discovery(
        identity: identity,
        store: store,
        dav: dav,
        client: path.client,
        reachability: reachability,
        peers: peers,
        policy: testPolicy,
        ownPort: () => path.server?.port,
        clock: clock,
        localAddresses: () async => <InternetAddress>[InternetAddress.loopbackIPv4],
      );
      path.pairing = PairWindow(
        identity: identity,
        store: store,
        friends: peers.friends,
        clock: clock,
      );
      await device.startServer();
      // WHY hier und nicht in `close`: Aufräumer laufen rückwärts – dieser also vor dem Löschen
      // des Temp-Ordners.  Sonst schriebe eine Gegenprüfung noch in einen gelöschten Ordner.
      addTearDown(() async {
        await device.stopServer();
        await path.discovery.settled();
      });
    }
    return device;
  }

  /// Wartet, bis keine Gegenprüfung (`hello` zurück, PROTOCOL §7) mehr läuft – auch die, die
  /// eine Gegenprüfung beim anderen Gerät auslöst.  WHY: sonst prüft sie erst nach einem
  /// `advance` und macht einen Weg frisch, den der Test für veraltet hält.
  Future<void> settleDiscovery() async {
    for (int round = 0; round < 3; round++) {
      await Future<void>.delayed(Duration.zero);
      await Future.wait(<Future<void>>[
        for (final TestDevice d in devices)
          if (d._direct case final TestDirect path) path.discovery.settled(),
      ]);
    }
  }

  /// Alle Dateien eines Elements auf dem Server (nur Namen).
  List<String> itemFiles(String itemId) =>
      fake.pathsUnder(ServerPaths.itemDir(itemId)).map((String p) => p.split('/').last).toList();

  bool itemExists(String itemId) => fake.exists(ServerPaths.itemDir(itemId));
}

/// Ein fertig verschlüsseltes Element, wie es ein Sender über die Leitung schickt.
/// WHY von Hand gebaut: Tests des Direkt-Servers sprechen das Protokoll Schritt für Schritt
/// (auch falsch) und brauchen dafür die einzelnen Bausteine.
class TestItem {
  TestItem._(this.manifest, this.sealedManifest, this.chunks);

  final Manifest manifest;
  final Uint8List sealedManifest;
  final List<Uint8List> chunks;

  String get id => manifest.itemId;

  /// [signer] abweichend von [sender] = gefälschter Absender.
  static Future<TestItem> build(
    TestDevice sender,
    List<TestDevice> to,
    List<int> data, {
    TestDevice? signer,
    String name = 'datei.bin',
    DateTime? createdAt,
    GroupKeys? keys,
    String? itemId,
  }) async {
    final Manifest manifest = Manifest(
      itemId: itemId ?? randomId(),
      sender: sender.id,
      recipients: to.map((TestDevice d) => d.id).toList(),
      createdAt: createdAt ?? sender.world.clock(),
      kind: ItemKind.file,
      clipboard: false,
      ttlSec: null,
      batchId: null,
      name: name,
      mime: 'application/octet-stream',
      size: data.length,
      sha256: Uint8List.fromList(hash.sha256.convert(data).bytes),
      chunkSize: testChunkBytes,
      chunkCount: Manifest.chunkCountFor(data.length, testChunkBytes),
      dek: randomBytes(32),
    );
    return TestItem._(
      manifest,
      await sealSigned(
        key: (keys ?? sender.identity.keys).meta,
        aad: Aad.manifest(manifest.itemId),
        body: manifest.toJson(),
        signer: (signer ?? sender).identity.keyPair,
      ),
      <Uint8List>[
        for (int i = 0; i < manifest.chunkCount; i++)
          await sealChunk(
            dek: manifest.dek,
            itemId: manifest.itemId,
            index: i,
            isLast: i == manifest.chunkCount - 1,
            plaintext: data.sublist(
              i * testChunkBytes,
              i * testChunkBytes + manifest.plainChunkLength(i),
            ),
          ),
      ],
    );
  }
}

/// Temp-Datei mit Zufallsinhalt (für große Elemente).
Future<File> randomFile(int size) async {
  final File file = File('${(await tempDir()).path}/quelle.bin');
  await file.writeAsBytes(randomBytes(size));
  return file;
}

/// [member] als eigenes Gerät der Gruppe (Gegenüber für den Direkt-Client).
Peer groupPeer(Member member) => Peer(
  device: TrustedDevice.fromRecord(member.identity.unapprovedRecord()),
  keys: member.identity.keys,
  friendId: null,
);

/// Macht [a] und [b] zu Freunden, als hätten sie gekoppelt (die Kopplung prüft `pairing_test`).
/// Beide bekommen denselben zufälligen `K_pair`.
Future<void> befriend(TestDevice a, TestDevice b) async {
  final Uint8List master = randomBytes(32);
  Friend of(TestDevice d, {required TestDevice by}) => Friend(
    device: TrustedDevice.fromRecord(d.identity.unapprovedRecord()),
    master: master,
    addedAt: a.world.clock(),
    alwaysAccept: false,
    pairedBy: by.id,
    devices: const <TrustedDevice>[],
    devicesAt: null,
  );
  await a.friends.add(of(b, by: a));
  await b.friends.add(of(a, by: b));
}
