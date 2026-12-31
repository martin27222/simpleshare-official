// WHAT: Einrichtung und Geräteliste gegen den Test-Server: anlegen, beitreten, zulassen, sperren.
// WHY: über echte Funktionen und echtes WebDAV-Protokoll: nur so sind Reihenfolge und Dateiformate mitgeprüft (Constitution: Integration ohne Nachbau der Abläufe).

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/group/device_registry.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/webdav/client.dart';

import '../support/fake_webdav.dart';
import '../support/harness.dart';

class Member {
  Member(this.identity, this.store, this.secrets, this.dav)
    : registry = DeviceRegistry(dav: dav, store: store, identity: identity);

  final Identity identity;
  final LocalStore store;
  final MemorySecretStore secrets;
  final ServerFiles dav;
  final DeviceRegistry registry;

  String get id => identity.deviceId;
}

void main() {
  late FakeWebDav server;
  late WebDavAccount account;

  setUp(() async {
    server = await FakeWebDav.start();
    account = WebDavAccount(baseUrl: server.baseUrl, user: 'user', password: 'pass');
  });

  tearDown(() => server.close());

  Future<Member> member(Identity identity, LocalStore store, MemorySecretStore secrets) async {
    final ServerFiles dav = openDav(account);
    addTearDown(dav.close);
    return Member(identity, store, secrets, dav);
  }

  Future<(Member, String)> found(String name) async {
    final LocalStore store = await tempStore();
    final MemorySecretStore secrets = MemorySecretStore();
    final CreatedGroup created = await createGroup(
      account: account,
      deviceName: name,
      platform: DevicePlatform.macos,
      store: store,
      secrets: secrets,
      kdf: fastKdf(),
    );
    return (await member(created.identity, store, secrets), created.code);
  }

  Future<(Member, JoinPreview)> join(String name, String code) async {
    final LocalStore store = await tempStore();
    final MemorySecretStore secrets = MemorySecretStore();
    final JoinPreview preview = await beginJoin(account: account, code: code);
    final Identity identity = await completeJoin(
      preview: preview,
      deviceName: name,
      platform: DevicePlatform.android,
      store: store,
      secrets: secrets,
    );
    return (await member(identity, store, secrets), preview);
  }

  List<String> ids(Iterable<DeviceRecord> records) =>
      records.map((DeviceRecord r) => r.id).toList();

  group('Gruppe anlegen', () {
    test('legt Ordner, group.json und eigenen Eintrag an; Code hat 7 Wörter', () async {
      final (Member mac, String code) = await found('Mac');
      expect(checkGroupCode(code).isValid, isTrue);
      expect(server.exists(ServerPaths.groupFile), isTrue);
      expect(server.exists(ServerPaths.itemsDir), isTrue);
      expect(server.pathsUnder(ServerPaths.devicesDir), <String>[
        '/${ServerPaths.deviceFile(mac.id)}',
      ]);
      final Object? group = jsonDecode(utf8.decode(server.file(ServerPaths.groupFile)!));
      expect((group! as Map<String, Object?>).keys.toSet(), <String>{'v', 'kdf', 'check'});
      final TrustState trust = (await mac.store.trust())!;
      expect(trust.devices.keys, <String>[mac.id]);
    });

    test('Server sieht weder Namen noch Schlüssel im Klartext', () async {
      final (Member mac, String code) = await found('GeheimerName');
      final List<int> all = <int>[
        for (final String path in server.pathsUnder('SimpleShare')) ...?server.file(path),
      ];
      final String visible = latin1.decode(all);
      expect(visible.contains('GeheimerName'), isFalse);
      expect(visible.contains(code.split(' ').first), isFalse);
      expect(visible.contains(b64Encode(mac.identity.keyPair.publicKey)), isFalse);
    });

    test('Identität übersteht Speichern und Laden', () async {
      final (Member mac, _) = await found('Mac');
      final Identity loaded = (await Identity.load(mac.secrets))!;
      expect(loaded.deviceId, mac.id);
      expect(loaded.name, 'Mac');
      expect(loaded.keyPair.publicKey, mac.identity.keyPair.publicKey);
      expect(loaded.keys.meta, mac.identity.keys.meta);
      expect(loaded.account.baseUrl, account.baseUrl);
      expect(await Identity.load(MemorySecretStore()), isNull);
    });

    test(
      'zweites Anlegen auf demselben Konto → GroupExistsException, nichts überschrieben',
      () async {
        await found('Mac');
        final Uint8List before = server.file(ServerPaths.groupFile)!;
        await expectLater(found('Zweiter'), throwsA(isA<GroupExistsException>()));
        expect(server.file(ServerPaths.groupFile), before);
      },
    );
  });

  group('Beitreten', () {
    test('falsche Form, falscher Code, keine Gruppe', () async {
      await expectLater(
        beginJoin(account: account, code: 'abacus zoom cone abacus zoom cone abacus'),
        throwsA(isA<NoGroupException>()),
      );
      final (_, String code) = await found('Mac');
      await expectLater(
        beginJoin(account: account, code: 'nur drei wörter'),
        throwsA(
          isA<CodeFormatException>().having((CodeFormatException e) => e.check.wordCount, 'n', 3),
        ),
      );
      final String other = generateGroupCode();
      expect(other, isNot(code));
      await expectLater(
        beginJoin(account: account, code: other),
        throwsA(isA<WrongCodeException>()),
      );
    });

    test('Code mit Großbuchstaben und doppelten Leerzeichen wird angenommen', () async {
      final (Member mac, String code) = await found('Mac');
      final JoinPreview preview = await beginJoin(
        account: account,
        code: '  ${code.toUpperCase().replaceAll(' ', '   ')}\n',
      );
      expect(ids(preview.trusted), <String>[mac.id]);
    });

    test('group.json mit unzulässigen KDF-Werten wird abgelehnt, bevor gerechnet wird', () async {
      final (_, String code) = await found('Mac');
      final Map<String, Object?> group =
          jsonDecode(utf8.decode(server.file(ServerPaths.groupFile)!)) as Map<String, Object?>;
      (group['kdf']! as Map<String, Object?>)['m'] = config.argon2MaxMemoryKiB * 100;
      server.plant(ServerPaths.groupFile, utf8.encode(jsonEncode(group)));
      await expectLater(
        beginJoin(account: account, code: code),
        throwsA(isA<GroupUnreadableException>()),
      );
      server.plant(ServerPaths.groupFile, utf8.encode('kein json'));
      await expectLater(
        beginJoin(account: account, code: code),
        throwsA(isA<GroupUnreadableException>()),
      );
    });
  });

  group('Zulassen', () {
    test(
      'ganzer Ablauf: Handy tritt bei, Mac lässt zu, Tablet kommt ohne zweite Frage dazu',
      () async {
        final (Member mac, String code) = await found('Mac');
        final (Member phone, JoinPreview phonePreview) = await join('Handy', code);
        expect(ids(phonePreview.trusted), <String>[mac.id]);

        // Mac wird einmal gefragt, nicht bei jedem Abruf erneut.
        DeviceView view = await mac.registry.refresh();
        expect(ids(view.pending), <String>[phone.id]);
        expect(ids(view.newlyPending), <String>[phone.id]);
        expect(ids((await mac.registry.refresh()).newlyPending), isEmpty);

        // Beide Geräte zeigen denselben Prüfcode.
        expect(
          verificationCode(view.pending.single.publicKey),
          verificationCode(phone.identity.keyPair.publicKey),
        );
        expect((await phone.registry.refresh()).selfApproved, isFalse);

        await mac.registry.approve(view.pending.single);
        view = await mac.registry.refresh();
        expect(view.trusted.keys.toSet(), <String>{mac.id, phone.id});
        expect(view.pending, isEmpty);
        expect((await phone.registry.refresh()).selfApproved, isTrue);

        // Drittes Gerät: sieht Mac und Handy; das Handy lässt zu; der Mac übernimmt ohne Frage.
        final (Member tablet, JoinPreview tabletPreview) = await join('Tablet', code);
        expect(ids(tabletPreview.trusted).toSet(), <String>{mac.id, phone.id});
        final DeviceView phoneView = await phone.registry.refresh();
        expect(ids(phoneView.pending), <String>[tablet.id]);
        await phone.registry.approve(phoneView.pending.single);
        view = await mac.registry.refresh();
        expect(view.trusted.keys.toSet(), <String>{mac.id, phone.id, tablet.id});
        expect(view.pending, isEmpty);
        expect(view.trusted[tablet.id]!.name, 'Tablet');
      },
    );

    test('je Abruf werden nur geänderte Einträge geladen', () async {
      final (Member mac, String code) = await found('Mac');
      await join('Handy', code);
      await mac.registry.refresh();
      final int before = server.count('GET', 'devices/');
      await mac.registry.refresh();
      await mac.registry.refresh();
      expect(server.count('GET', 'devices/'), before);
    });

    test(
      'Eintrag nach der Anzeige ausgetauscht → zugelassen wird nur der gezeigte Schlüssel',
      () async {
        final (Member mac, String code) = await found('Mac');
        final (Member phone, _) = await join('Handy', code);
        final DeviceRecord shown = (await mac.registry.refresh()).pending.single;

        // Angreifer mit Gruppenschlüssel legt unter der ID des Handys seinen Schlüssel ab.
        final DeviceKeyPair evil = await DeviceKeyPair.generate();
        Future<void> plantEvil() async => server.plant(
          ServerPaths.deviceFile(phone.id),
          await DeviceRegistry.sealRecord(
            DeviceRecord(
              id: phone.id,
              name: 'Handy',
              platform: DevicePlatform.android,
              publicKey: evil.publicKey,
              createdAt: DateTime.utc(2026),
              approvedBy: null,
              approvalSig: null,
            ),
            mac.identity.keys.meta,
          ),
        );
        await plantEvil();
        await mac.registry.approve(shown);
        TrustState trust = (await mac.store.trust())!;
        expect(trust.devices[phone.id]!.publicKey, phone.identity.keyPair.publicKey);

        // Späterer Austausch: bekannter Schlüssel bleibt, Eintrag wird ignoriert.
        await plantEvil();
        final DeviceView view = await mac.registry.refresh();
        expect(view.pending, isEmpty);
        trust = (await mac.store.trust())!;
        expect(trust.devices[phone.id]!.publicKey, phone.identity.keyPair.publicKey);
      },
    );

    test('sperren: wartendes Gerät wird nie wieder gemeldet', () async {
      final (Member mac, String code) = await found('Mac');
      final (Member phone, _) = await join('Handy', code);
      await mac.registry.refresh();
      await mac.registry.block(phone.id);
      final DeviceView view = await mac.registry.refresh();
      expect(view.pending, isEmpty);
      expect(view.trusted.keys, <String>[mac.id]);
      await expectLater(mac.registry.block(mac.id), throwsStateError);
    });

    test('Müll und verschobene Einträge im Geräte-Ordner werden ignoriert', () async {
      final (Member mac, _) = await found('Mac');
      final String otherId = randomId();
      // Server ohne Schlüssel: beliebige Bytes.
      server.plant(ServerPaths.deviceFile(randomId()), randomBytes(200));
      // Gültiger Eintrag des Macs, aber unter fremder ID abgelegt.
      server.plant(ServerPaths.deviceFile(otherId), server.file(ServerPaths.deviceFile(mac.id))!);
      server.plant('${ServerPaths.devicesDir}/notizen.txt', utf8.encode('hallo'));
      final DeviceView view = await mac.registry.refresh();
      expect(view.pending, isEmpty);
      expect(view.trusted.keys, <String>[mac.id]);
    });

    test('eigener Eintrag gelöscht → wird neu angelegt', () async {
      final (Member mac, _) = await found('Mac');
      server.remove(ServerPaths.deviceFile(mac.id));
      await mac.registry.refresh();
      expect(server.exists(ServerPaths.deviceFile(mac.id)), isTrue);
    });

    test('ohne Einrichtung → GroupMissingException', () async {
      final (Member mac, _) = await found('Mac');
      final DeviceRegistry fresh = DeviceRegistry(
        dav: mac.dav,
        store: await tempStore(),
        identity: mac.identity,
      );
      await expectLater(fresh.refresh(), throwsA(isA<GroupMissingException>()));
    });
  });
}
