// WHAT: Server-Umzug (PLAN D41): Spiegeln, Hinweis, Folgen – gegen zwei WebDAV-Nachbauten.
// WHY: echte Einrichtung statt Nachbau der Dateien: nur so sind Formate und Reihenfolge mitgeprüft.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/group/device_registry.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/link_account.dart';
import 'package:simpleshare/core/group/server_move.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

import '../support/fake_webdav.dart';
import '../support/harness.dart';

class Device {
  Device(this.identity, this.store);

  Identity identity;
  final LocalStore store;
  int outbox = 0;

  Future<DeviceView> refresh() async {
    final DeviceRegistry registry = DeviceRegistry(
      dav: openDav(identity.account),
      store: store,
      identity: identity,
    );
    try {
      return await registry.refresh();
    } finally {
      registry.dav.close();
    }
  }

  Future<MoveContext> context({bool selfApproved = true, Future<int> Function()? outbox}) async =>
      MoveContext(
        identity: identity,
        trustedKeys: <String, Uint8List>{
          for (final TrustedDevice d in (await store.trust())!.devices.values) d.id: d.publicKey,
        },
        selfApproved: selfApproved,
        openOutbox: outbox ?? () async => this.outbox,
      );

  Future<void> moveTo(FakeWebDav server) async =>
      identity = await moveGroup(context: await context(), target: accountOf(server));

  Future<void> follow(FakeWebDav server) async =>
      identity = await followMove(context: await context(), target: accountOf(server));
}

WebDavAccount accountOf(FakeWebDav server) =>
    WebDavAccount(baseUrl: server.baseUrl, user: 'user', password: 'pass');

void main() {
  late FakeWebDav a;
  late FakeWebDav b;
  late Device mac;
  late Device phone;

  setUp(() async {
    a = await FakeWebDav.start();
    b = await FakeWebDav.start();
    addTearDown(a.close);
    addTearDown(b.close);
    final LocalStore macStore = await tempStore();
    final CreatedGroup created = await createGroup(
      account: accountOf(a),
      deviceName: 'Mac',
      platform: DevicePlatform.macos,
      store: macStore,
      secrets: MemorySecretStore(),
      kdf: fastKdf(),
    );
    mac = Device(created.identity, macStore);
    final LocalStore phoneStore = await tempStore();
    final JoinPreview preview = await beginJoin(account: accountOf(a), code: created.code);
    phone = Device(
      await completeJoin(
        preview: preview,
        deviceName: 'Handy',
        platform: DevicePlatform.android,
        store: phoneStore,
        secrets: MemorySecretStore(),
      ),
      phoneStore,
    );
    final DeviceRegistry registry = DeviceRegistry(
      dav: openDav(mac.identity.account),
      store: mac.store,
      identity: mac.identity,
    );
    await registry.approve((await registry.refresh()).pending.single);
    registry.dav.close();
    await phone.refresh();
  });

  Future<Uint8List> notice(
    Identity signerIdentity,
    DeviceKeyPair signer, {
    required Uri url,
    required Uri from,
    DateTime? at,
  }) => sealSigned(
    key: signerIdentity.keys.meta,
    aad: Aad.moved,
    body: ServerMoveNotice(
      url: url,
      from: from,
      by: signerIdentity.deviceId,
      movedAt: at ?? DateTime.now().toUtc(),
    ).toJson(),
    signer: signer,
  );

  test('Umzug spiegelt Gruppe + Geräte, Hinweis auf altem Server; Handy folgt', () async {
    a.plant(ServerPaths.presenceFile(mac.identity.deviceId), <int>[1, 2]);
    a.plant('${ServerPaths.devicesDir}/fremd.txt', <int>[9]);

    await mac.moveTo(b);

    expect(mac.identity.account.sameServer(accountOf(b)), isTrue);
    expect(mac.identity.serverSince, isNotNull);
    expect(b.file(ServerPaths.groupFile), a.file(ServerPaths.groupFile));
    for (final String id in <String>[mac.identity.deviceId, phone.identity.deviceId]) {
      expect(b.file(ServerPaths.deviceFile(id)), a.file(ServerPaths.deviceFile(id)));
    }
    expect(b.file(ServerPaths.presenceFile(mac.identity.deviceId)), <int>[1, 2]);
    expect(b.exists('${ServerPaths.devicesDir}/fremd.txt'), isFalse);
    expect(b.exists(ServerPaths.movedFile), isFalse);
    expect(a.exists(ServerPaths.movedFile), isTrue);
    final DeviceView macView = await mac.refresh();
    expect(macView.moved, isNull);
    expect(macView.trusted.keys, contains(phone.identity.deviceId));

    final DeviceView phoneView = await phone.refresh();
    expect(phoneView.moved?.url, b.baseUrl);
    expect(phoneView.moved?.by, mac.identity.deviceId);

    // Eigener Eintrag hat sich nach der Kopie geändert → kommt beim Folgen mit.
    a.plant(ServerPaths.presenceFile(phone.identity.deviceId), <int>[7]);
    await phone.follow(b);
    expect(b.file(ServerPaths.presenceFile(phone.identity.deviceId)), <int>[7]);
    final DeviceView after = await phone.refresh();
    expect(after.moved, isNull);
    expect(after.selfApproved, isTrue);
    expect(after.trusted.keys, contains(mac.identity.deviceId));
  });

  test('Offene Sendungen oder neue Outbox während der Kopie → kein Hinweis', () async {
    a.plant('${ServerPaths.itemsDir}/${randomId()}/chunk-00000.bin', <int>[1]);
    await expectLater(
      mac.moveTo(b),
      throwsA(isA<MoveOpenItems>().having((MoveOpenItems e) => e.count, 'count', 1)),
    );
    expect(b.exists(ServerPaths.groupFile), isFalse);
    a.remove(ServerPaths.itemsDir);
    a.plant('${ServerPaths.itemsDir}/.keep', const <int>[]);
    a.remove('${ServerPaths.itemsDir}/.keep');

    int calls = 0;
    await expectLater(
      moveGroup(
        context: await mac.context(outbox: () async => calls++ == 0 ? 0 : 1),
        target: accountOf(b),
      ),
      throwsA(isA<MoveOutboxNotEmpty>()),
    );
    expect(calls, 2);
    expect(a.exists(ServerPaths.movedFile), isFalse);
  });

  test('Abgelehnte Ziele: gleich, fremd, leer, ungültig, nicht zugelassen', () async {
    await expectLater(mac.moveTo(a), throwsA(isA<MoveSameServer>()));
    await expectLater(phone.follow(b), throwsA(isA<MoveNoGroup>()));
    await expectLater(
      moveGroup(
        context: await mac.context(),
        target: WebDavAccount(baseUrl: Uri.parse('http://example.org/'), user: 'u', password: 'p'),
      ),
      throwsA(isA<MoveBadUrl>()),
    );
    await expectLater(
      moveGroup(context: await mac.context(selfApproved: false), target: accountOf(b)),
      throwsA(isA<MoveNotApproved>()),
    );
    await createGroup(
      account: accountOf(b),
      deviceName: 'Fremd',
      platform: DevicePlatform.linux,
      store: await tempStore(),
      secrets: MemorySecretStore(),
      kdf: fastKdf(),
    );
    await expectLater(mac.moveTo(b), throwsA(isA<MoveForeignGroup>()));
    await expectLater(phone.follow(b), throwsA(isA<MoveForeignGroup>()));
    expect(a.exists(ServerPaths.movedFile), isFalse);
  });

  test(
    'Wiederholung nach Abbruch; Rückumzug räumt Altes; Nachzügler darf nicht umziehen',
    () async {
      b.plant(ServerPaths.groupFile, a.file(ServerPaths.groupFile)!);
      await mac.moveTo(b);
      await phone.follow(b);

      // Auf B widerrufener Link-Eintrag liegt auf A noch → muss beim Rückumzug verschwinden.
      final String staleLink = ServerPaths.linkRecordFile(randomId());
      a.plant(staleLink, <int>[5]);
      await mac.moveTo(a);
      expect(a.exists(ServerPaths.movedFile), isFalse);
      expect(a.exists(staleLink), isFalse);
      expect(b.exists(ServerPaths.movedFile), isTrue);
      expect((await phone.refresh()).moved?.url, a.baseUrl);

      // Handy steht noch auf B, wo die Gruppe weggezogen ist → nur folgen erlaubt.
      await expectLater(phone.moveTo(a), throwsA(isA<MoveAlreadyMoved>()));
      await phone.follow(a);
      expect((await phone.refresh()).moved, isNull);
    },
  );

  test('Hinweis gilt nicht: fremder Unterzeichner, falsche Signatur, Vertrauen entzogen', () async {
    final DeviceKeyPair stranger = await DeviceKeyPair.generate();
    final Uri target = Uri.parse('https://ziel.example.org/');
    a.plant(
      ServerPaths.movedFile,
      await notice(mac.identity, stranger, url: target, from: a.baseUrl),
    );
    expect((await phone.refresh()).moved, isNull);

    a.plant(
      ServerPaths.movedFile,
      await notice(mac.identity, mac.identity.keyPair, url: target, from: a.baseUrl),
    );
    expect((await phone.refresh()).moved?.url, target);

    final TrustState trust = (await phone.store.trust())!;
    await phone.store.saveTrust(
      TrustState(
        devices: <String, TrustedDevice>{...trust.devices}..remove(mac.identity.deviceId),
        blocked: trust.blocked,
        announced: trust.announced,
      ),
    );
    expect(
      await checkMoveNotice(a.file(ServerPaths.movedFile)!, phone.identity, <String, Uint8List>{}),
      isNull,
    );
  });

  test(
    'Hinweis gilt nicht: anderer Quell-Server, Ziel hierher, älter als eigener Wechsel',
    () async {
      final Map<String, Uint8List> keys = <String, Uint8List>{
        mac.identity.deviceId: mac.identity.keyPair.publicKey,
      };
      final Uri target = Uri.parse('https://ziel.example.org/');
      Future<ServerMoveNotice?> check(Identity reader, Uri from, Uri url, DateTime at) async =>
          checkMoveNotice(
            await notice(mac.identity, mac.identity.keyPair, url: url, from: from, at: at),
            reader,
            keys,
          );
      final DateTime now = DateTime.now().toUtc();
      expect(await check(phone.identity, a.baseUrl, target, now), isNotNull);
      expect(await check(phone.identity, b.baseUrl, target, now), isNull);
      expect(await check(phone.identity, a.baseUrl, a.baseUrl, now), isNull);

      final Identity switched = phone.identity.withAccount(accountOf(a), now);
      expect(
        await check(switched, a.baseUrl, target, now.subtract(const Duration(hours: 1))),
        isNull,
      );
      expect(
        await check(switched, a.baseUrl, target, now.subtract(const Duration(minutes: 1))),
        isNotNull,
      );
    },
  );

  test('Identität: Zeitpunkt des Wechsels übersteht Speichern', () async {
    final MemorySecretStore secrets = MemorySecretStore();
    await mac.identity.save(secrets);
    expect((await Identity.load(secrets))!.serverSince, isNull);
    final DateTime at = DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true);
    await mac.identity.withAccount(accountOf(b), at).save(secrets);
    final Identity loaded = (await Identity.load(secrets))!;
    expect(loaded.serverSince, at);
    expect(loaded.account.sameServer(accountOf(b)), isTrue);
  });

  test('Link-Konto: einmal aus dem Gruppen-Konto, danach unabhängig', () async {
    final MemorySecretStore secrets = MemorySecretStore();
    await expectLater(loadLinkAccount(secrets), throwsStateError);
    await ensureLinkAccount(secrets, mac.identity);
    expect((await loadLinkAccount(secrets)).sameServer(accountOf(a)), isTrue);
    await ensureLinkAccount(secrets, mac.identity.withAccount(accountOf(b), DateTime.now()));
    expect((await loadLinkAccount(secrets)).sameServer(accountOf(a)), isTrue);
  });

  test('Gleicher Server trotz anderer Schreibweise; Adresse ohne Zugangsdaten', () {
    bool same(String x, String y) => sameServerUrl(Uri.parse(x), Uri.parse(y));
    expect(same('https://A.example.org/dav', 'https://a.example.org/dav/'), isTrue);
    expect(same('https://a.example.org/dav', 'https://a.example.org/other/'), isFalse);
    expect(same('https://a.example.org/', 'https://b.example.org/'), isFalse);
    expect(() => checkMoveUrl(Uri.parse('https://u:p@example.org/')), throwsFormatException);
    expect(() => checkMoveUrl(Uri.parse('http://example.org/')), throwsFormatException);
  });
}
