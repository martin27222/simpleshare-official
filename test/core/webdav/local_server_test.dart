// WHAT: Lokaler Ordner als Gruppen-Server (Gerät ohne Konto, Plan F_freunde E1): Verhalten wie WebDAV und echter Sync darüber.
// WHY: Sync-Läufe: belegt, dass der unveränderte Codepfad trägt.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/link_account.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/webdav/local_server.dart';
import 'package:simpleshare/core/webdav/server_files.dart';

import '../../support/harness.dart';
import '../../support/world.dart';

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('LocalServerFiles', () {
    late Directory root;
    late LocalServerFiles dav;
    final DateTime fixed = DateTime.utc(2026, 12, 26, 10);

    setUp(() async {
      root = Directory(p.join((await tempDir()).path, 'server'));
      dav = LocalServerFiles(root, clock: () => fixed);
      expect(await dav.mkcol(''), isTrue);
    });

    test('Ordner, Schreiben, Lesen, Liste mit Größe und Zeit der Uhr', () async {
      expect(await dav.mkcol('items'), isTrue);
      expect(await dav.mkcol('items'), isFalse);
      await dav.put('items/a.bin', _b('hallo'));
      expect(await dav.get('items/a.bin', maxBytes: 100), _b('hallo'));
      final DavListing listing = (await dav.list('items'))!;
      expect(listing.serverTime, fixed);
      final DavEntry entry = listing.children.single;
      expect(
        (entry.name, entry.size, entry.isCollection, entry.modified),
        ('a.bin', 5, false, fixed),
      );
      expect(listing.self?.isCollection, isTrue);
    });

    test('fehlt etwas: null bzw. Erfolg wie bei WebDAV', () async {
      expect(await dav.get('nichts.bin', maxBytes: 10), isNull);
      expect(await dav.list('nichts'), isNull);
      await dav.deleteFile('nichts.bin');
      await dav.deleteDir('nichts');
    });

    test('ohne Elternordner: 409; Verschieben ohne Quelle: 404', () async {
      await expectLater(
        dav.put('fehlt/a.bin', _b('x')),
        throwsA(isA<WebDavStatusException>().having((e) => e.status, 'status', 409)),
      );
      await expectLater(
        dav.mkcol('fehlt/unter'),
        throwsA(isA<WebDavStatusException>().having((e) => e.status, 'status', 409)),
      );
      await expectLater(
        dav.move('a.bin', 'b.bin'),
        throwsA(isA<WebDavStatusException>().having((e) => e.status, 'status', 404)),
      );
    });

    test('zu groß: Abbruch vor dem Lesen', () async {
      await dav.put('a.bin', randomBytes(11));
      await expectLater(dav.get('a.bin', maxBytes: 10), throwsA(isA<WebDavProtocolException>()));
    });

    test('putIfAbsent: gleichzeitig gewinnt genau einer, Inhalt bleibt', () async {
      final List<bool> won = await Future.wait(<Future<bool>>[
        for (int i = 0; i < 8; i++) dav.putIfAbsent('group.json', _b('$i')),
      ]);
      expect(won.where((bool w) => w).length, 1);
      final String kept = utf8.decode((await dav.get('group.json', maxBytes: 10))!);
      expect(won[int.parse(kept)], isTrue);
      expect(await dav.putIfAbsent('group.json', _b('neu')), isFalse);
    });

    test('Verschieben überschreibt, Ordner löschen nimmt den Inhalt mit', () async {
      await dav.mkcol('d');
      await dav.put('d/a', _b('a'));
      await dav.put('d/b', _b('b'));
      await dav.move('d/a', 'd/b');
      expect(await dav.get('d/b', maxBytes: 10), _b('a'));
      expect(await dav.get('d/a', maxBytes: 10), isNull);
      await dav.deleteDir('d');
      expect(await dav.list('d'), isNull);
    });

    test('Zwischendateien tauchen nie in der Liste auf', () async {
      await dav.put('a.bin', randomBytes(1000));
      expect((await dav.list(''))!.children.map((DavEntry e) => e.name), <String>['a.bin']);
    });

    test('Löschen mit falscher Art wirft statt still nichts zu tun', () async {
      await dav.mkcol('d');
      await dav.put('f', _b('x'));
      await expectLater(dav.deleteFile('d'), throwsA(isA<WebDavStatusException>()));
      await expectLater(dav.deleteDir('f'), throwsA(isA<WebDavStatusException>()));
    });

    test('Pfade nie außerhalb des Ordners', () async {
      for (final String bad in <String>['../x', 'a/../../x', './x', r'a\..\x']) {
        await expectLater(dav.put(bad, _b('x')), throwsArgumentError, reason: bad);
        await expectLater(dav.deleteDir(bad), throwsArgumentError, reason: bad);
      }
      expect(await File(p.join(root.parent.path, 'x')).exists(), isFalse);
    });
  });

  group('Gerät ohne Konto', () {
    Future<Identity> create(LocalStore store, SecretStore secrets) => createLocalGroup(
      deviceName: 'Mac',
      platform: DevicePlatform.macos,
      store: store,
      secrets: secrets,
      clock: systemClock,
    );

    test(
      'Einrichten: lokale Gruppe, kein Link-Konto, kein group.json, Ordner im Datenordner',
      () async {
        final LocalStore store = await tempStore();
        final MemorySecretStore secrets = MemorySecretStore();
        final Identity identity = await create(store, secrets);
        expect(identity.localOnly, isTrue);
        await ensureLinkAccount(secrets, identity);
        await expectLater(loadLinkAccount(secrets), throwsA(anything));
        final ServerFiles dav = await openGroupServer(
          identity.account,
          dataDir: store.root,
          clock: systemClock,
        );
        expect(await dav.get(ServerPaths.groupFile, maxBytes: config.maxMetaBytes), isNull);
        expect(
          await dav.get(ServerPaths.deviceFile(identity.deviceId), maxBytes: 1 << 16),
          isNotNull,
        );
        expect(
          Directory(p.join(store.root.path, config.localServerDir)).existsSync(),
          isTrue,
          reason: 'Ordner hängt am Datenordner, nicht an einem gespeicherten Pfad',
        );
        expect((await Identity.load(secrets))!.account.isLocal, isTrue);
      },
    );

    test(
      'Abbruch vor dem Speichern: neuer Versuch hinterlässt genau einen Geräte-Eintrag',
      () async {
        final LocalStore store = await tempStore();
        await expectLater(create(store, _FailingSecrets()), throwsA(isA<StateError>()));
        final Identity identity = await create(store, MemorySecretStore());
        final ServerFiles dav = await openGroupServer(
          identity.account,
          dataDir: store.root,
          clock: systemClock,
        );
        final DavListing devices = (await dav.list(ServerPaths.devicesDir))!;
        expect(devices.children.map((DavEntry e) => e.name), <String>[
          p.basename(ServerPaths.deviceFile(identity.deviceId)),
        ]);
      },
    );

    test('Zwischendateien eines Absturzes verschwinden beim Öffnen', () async {
      final Directory data = await tempDir();
      final Directory staging = Directory('${p.join(data.path, config.localServerDir)}.tmp');
      await File(p.join(staging.path, 'rest')).create(recursive: true);
      await openGroupServer(WebDavAccount.local(), dataDir: data, clock: systemClock);
      expect(staging.existsSync(), isFalse);
    });

    test(
      'Lokales Konto ist nie ein WebDAV-Konto: Einrichten mit Code, Beitritt, Umzug werfen',
      () async {
        expect(WebDavAccount.local().isLocal, isTrue);
        expect(() => openDav(WebDavAccount.local()), throwsArgumentError);
        final WebDavAccount real = WebDavAccount(
          baseUrl: Uri.parse(config.defaultWebDavUrl),
          user: 'u',
          password: 'p',
        );
        expect(real.isLocal, isFalse);
        await expectLater(
          createGroup(
            account: WebDavAccount.local(),
            deviceName: 'x',
            platform: DevicePlatform.linux,
            store: await tempStore(),
            secrets: MemorySecretStore(),
            kdf: fastKdf(),
          ),
          throwsArgumentError,
        );
      },
    );
  });

  group('Sync über den lokalen Ordner', () {
    late TestWorld world;
    late TestDevice mac;
    late TestDevice phone;

    setUp(() async {
      world = await TestWorld.local();
      mac = await world.addDevice('Mac');
      phone = await world.addDevice('Handy');
    });

    test('Datei über zwei Chunks und Text: hin, bestätigt, Ordner leer', () async {
      final Uint8List data = randomBytes(config.chunkBytes + 1024);
      final String file = await mac.sendFile(data, to: <TestDevice>[phone], name: 'Film.mp4');
      final String text = await mac.sendText('Hallo');

      expect((await mac.sync()).stop, SyncStop.done);
      expect((await phone.sync()).stop, SyncStop.done);
      expect(await phone.received(file), data);
      expect(utf8.decode(await phone.received(text)), 'Hallo');

      expect((await mac.sync()).stop, SyncStop.done);
      expect(
        mac.eventsOf<OutboxFinished>().map((OutboxFinished e) => e.outcome).toSet(),
        <HistoryOutcome>{HistoryOutcome.delivered},
      );
      expect((await mac.dav.list(ServerPaths.itemsDir))!.children, isEmpty);
    });
  });
}

class _FailingSecrets extends MemorySecretStore {
  @override
  Future<void> write(String key, String value) async => throw StateError('Schlüsselbund voll');
}
