// WHAT: Ablaufsteuerung im Ganzen: Einrichtung, Senden aus Teilen-Dialog/Kachel/App, Absichten des Systems – gegen den WebDAV-Nachbau, Betriebssystem als Nachbau (PLAN §5, D2, D3, D6, D28, D34).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/server_move.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

import '../support/fake_port.dart';
import '../support/fake_webdav.dart';
import '../support/harness.dart';
import '../support/world.dart';

class App {
  App(this.controller, this.platform) {
    controller.messages.listen(messages.add);
  }

  final AppController controller;
  final FakePlatform platform;
  final List<UiMessage> messages = <UiMessage>[];

  String get id => controller.node.identity.deviceId;
}

Future<App> launch(FakePlatform platform, {DateTime Function()? clock}) async {
  final AppController controller = AppController(
    platform: platform,
    clock: clock ?? () => DateTime.now().toUtc(),
    policy: testPolicy,
    directPort: 0,
    chunkBytes: testChunkBytes,
    kdf: fastKdf(),
  );
  final App app = App(controller, platform);
  await controller.start();
  addTearDown(controller.shutdown);
  return app;
}

Future<IncomingFile> tempFile(String name, List<int> bytes, {String? mime}) async {
  final File file = File(p.join((await tempDir()).path, name));
  await file.writeAsBytes(bytes);
  return IncomingFile(path: file.path, name: name, mime: mime);
}

/// Wartet, bis [done] stimmt.  WHY keine feste Wartezeit: eine Absicht des Systems wird
/// nebenläufig verarbeitet; auf einem langsamen Rechner (CI) dauert das beliebig lange.
Future<void> until(bool Function() done) async {
  final DateTime end = DateTime.now().add(const Duration(seconds: 20));
  while (!done()) {
    if (DateTime.now().isAfter(end)) {
      fail('Bedingung nach 20 s nicht erfüllt');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('Einrichtung', () {
    late FakeWebDav server;
    late WebDavAccount account;

    setUp(() async {
      server = await FakeWebDav.start();
      addTearDown(server.close);
      account = WebDavAccount(baseUrl: server.baseUrl, user: 'user', password: 'pass');
    });

    test('Ohne Identität: Einrichtung; Geteiltes wird verworfen und gemeldet', () async {
      final App app = await launch(FakePlatform(await tempDir()));
      expect(app.controller.phase, AppPhase.setup);
      expect(app.platform.isReady, isTrue);

      final IncomingFile file = await tempFile('a.txt', <int>[1, 2, 3]);
      app.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[file]), shortcutDeviceId: null));
      await until(() => app.messages.isNotEmpty);

      expect(app.messages.single, isA<NotSetUp>());
      expect(File(file.path).existsSync(), isFalse);
    });

    test('Gruppe anlegen zeigt den Code einmal; zweites Gerät tritt bei und wird zugelassen '
        '(D2, D3)', () async {
      final App first = await launch(FakePlatform(await tempDir()), clock: () => server.now);
      await first.controller.createGroup(account: account, deviceName: 'Handy');
      final String code = first.controller.freshCode!;
      expect(code.split(' '), hasLength(7));
      expect(first.controller.phase, AppPhase.setup);

      await first.controller.codeNoted();
      expect(first.controller.phase, AppPhase.ready);
      expect(first.controller.freshCode, isNull);
      expect(first.platform.notificationRequests, 1);

      final App second = await launch(
        FakePlatform(await tempDir(), kind: DevicePlatform.linux),
        clock: () => server.now,
      );
      final JoinPreview preview = await second.controller.beginJoin(account: account, code: code);
      expect(preview.trusted.map((DeviceRecord d) => d.name), <String>['Handy']);
      await second.controller.completeJoin(preview: preview, deviceName: 'Mac');
      expect(second.controller.phase, AppPhase.ready);
      expect(second.controller.view!.devices?.selfApproved ?? false, isFalse);

      await first.controller.syncNow();
      final DeviceRecord waiting = first.controller.view!.devices!.pending.single;
      expect(waiting.name, 'Mac');
      await first.controller.approveDevice(waiting);
      await second.controller.syncNow();

      expect(second.controller.view!.devices!.selfApproved, isTrue);
      expect(first.controller.view!.trust.devices.keys, contains(second.id));
    });

    test('Falscher Code wird abgelehnt', () async {
      final App first = await launch(FakePlatform(await tempDir()), clock: () => server.now);
      await first.controller.createGroup(account: account, deviceName: 'Handy');
      final App second = await launch(FakePlatform(await tempDir()), clock: () => server.now);

      expect(
        second.controller.beginJoin(account: account, code: 'nur drei wörter'),
        throwsA(isA<CodeFormatException>()),
      );
    });

    test('Ohne Konto: lokale Gruppe startet sofort, auch nach Neustart (F_freunde E1)', () async {
      final FakePlatform platform = FakePlatform(await tempDir());
      final App first = await launch(platform);
      await first.controller.createLocalGroup(deviceName: 'Mac');
      expect(first.controller.phase, AppPhase.ready);
      expect(first.controller.freshCode, isNull);
      expect(first.controller.hasServer, isFalse);
      expect(
        first.controller.node.settings.backgroundTailnet,
        isFalse,
        reason: 'Schalter ausgeblendet',
      );
      await first.controller.node.sync();
      await first.controller.shutdown();

      final FakePlatform again = FakePlatform(await platform.dataDir());
      again.secrets.values.addAll(platform.secrets.values);
      final AppController controller = AppController(
        platform: again,
        policy: testPolicy,
        directPort: 0,
        chunkBytes: testChunkBytes,
      );
      await controller.start();
      addTearDown(controller.shutdown);
      expect(controller.phase, AppPhase.ready);
      expect(controller.hasServer, isFalse);
    });

    test('Neustart mit gespeicherter Identität startet ohne Einrichtung', () async {
      final FakePlatform platform = FakePlatform(await tempDir());
      final App first = await launch(platform, clock: () => server.now);
      await first.controller.createGroup(account: account, deviceName: 'Handy');
      await first.controller.codeNoted();
      await first.controller.shutdown();

      final FakePlatform again = FakePlatform(await platform.dataDir());
      again.secrets.values.addAll(platform.secrets.values);
      final AppController controller = AppController(
        platform: again,
        clock: () => server.now,
        policy: testPolicy,
        directPort: 0,
        chunkBytes: testChunkBytes,
      );
      await controller.start();
      addTearDown(controller.shutdown);

      expect(controller.phase, AppPhase.ready);
      expect(controller.node.identity.name, 'Handy');
    });
  });

  group('Senden', () {
    late TestWorld world;
    late App phone;
    late App mac;

    Future<App> open(String name) async {
      final Member member = await world.addMember(name, platform: DevicePlatform.android);
      final FakePlatform platform = FakePlatform(member.store.root);
      await member.identity.save(platform.secrets);
      return launch(platform, clock: world.clock);
    }

    setUp(() async {
      world = await TestWorld.start();
      phone = await open('Handy');
      mac = await open('Mac');
    });

    test('Text aus dem Teilen-Dialog geht ohne Auswahl an alle; danach zurück (D6)', () async {
      phone.platform.emit(const ShareIntent(SharedText('hallo'), shortcutDeviceId: null));
      await until(() => phone.platform.left == 1);

      expect(phone.controller.pendingSend, isNull);
      expect(await phone.controller.store.outbox(), hasLength(1));
      expect(phone.platform.left, 1);

      await phone.controller.node.sync();
      await mac.controller.syncNow();
      expect(mac.platform.clipboardText, 'hallo');
    });

    test('Datei wartet auf den Empfänger; Tipp sendet und verlässt die App (D6)', () async {
      final IncomingFile file = await tempFile('bild.jpg', <int>[9, 9], mime: 'image/jpeg');
      phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[file]), shortcutDeviceId: null));
      await until(() => phone.controller.pendingSend != null);

      expect(phone.controller.pendingSend!.itemIds, hasLength(1));
      expect(phone.platform.left, 0);
      // Die Empfängerliste braucht ein Fenster (macOS läuft auch ohne).
      await until(() => phone.platform.shown == 1);

      await phone.controller.chooseRecipient(SendToDevices(<String>[mac.id]), zip: false);
      expect(phone.controller.pendingSend, isNull);
      expect(phone.platform.left, 1);

      await phone.controller.node.sync();
      await mac.controller.syncNow();
      expect(mac.platform.saved.single.name, 'bild.jpg');
    });

    test(
      'Zweites Teilen bei offener Empfängerliste ersetzt das erste; Ausgelassenes gemeldet',
      () async {
        final IncomingFile a = await tempFile('a.txt', <int>[1], mime: 'text/plain');
        final IncomingFile b = await tempFile('b.txt', <int>[2], mime: 'text/plain');
        phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[a]), shortcutDeviceId: null));
        await until(() => phone.controller.pendingSend != null);
        final List<String> first = phone.controller.pendingSend!.itemIds;
        phone.platform.emit(
          ShareIntent(SharedFiles(<IncomingFile>[b], skipped: 2), shortcutDeviceId: null),
        );
        await until(() => phone.controller.pendingSend?.itemIds != first);
        expect((await phone.controller.store.outbox()).single.meta.name, 'b.txt');
        expect(phone.messages.whereType<FilesSkipped>().single.count, 2);
      },
    );

    test(
      'Nur Ausgelassenes (z. B. ein Ordner): Meldung im gezeigten Fenster, nichts gesendet',
      () async {
        phone.platform.emit(
          const ShareIntent(SharedFiles(<IncomingFile>[], skipped: 1), shortcutDeviceId: null),
        );
        await until(() => phone.platform.shown == 1);
        expect(phone.messages.whereType<FilesSkipped>().single.count, 1);
        expect(await phone.controller.store.outbox(), isEmpty);
        expect(phone.controller.pendingSend, isNull);
      },
    );

    test('Als ZIP senden: mehrere Dateien kommen als EINE ZIP-Datei an (D43)', () async {
      final IncomingFile a = await tempFile('bild.jpg', <int>[1, 2, 3], mime: 'image/jpeg');
      final IncomingFile b = await tempFile('notiz.txt', utf8.encode('hallo'), mime: 'text/plain');
      phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[a, b]), shortcutDeviceId: null));
      await until(() => phone.controller.pendingSend != null);
      expect(phone.controller.pendingSend!.itemIds, hasLength(2));

      await phone.controller.chooseRecipient(SendToDevices(<String>[mac.id]), zip: true);
      final OutboxEntry entry = (await phone.controller.store.outbox()).single;
      expect(entry.meta.name, matches(RegExp(r'^simpleshare-\d{8}-\d{4}\.zip$')));
      expect(entry.meta.mime, 'application/zip');
      expect(entry.meta.batchId, isNull);
      // Zwischen-ZIP ist weg (nur die Outbox hält die Daten).
      expect(Directory(p.join(phone.controller.store.root.path, 'packwork')).listSync(), isEmpty);

      await phone.controller.node.sync();
      await mac.controller.syncNow();
      final SavedFile saved = mac.platform.saved.single;
      expect(saved.name, entry.meta.name);
      final String text = latin1.decode(saved.bytes);
      expect(text.startsWith('PK'), isTrue);
      expect(text, allOf(contains('bild.jpg'), contains('notiz.txt')));
    });

    test('mehrere Dateien an einen Freund: immer EIN ZIP (1 offenes Element je Freund)', () async {
      final IncomingFile a = await tempFile('a.txt', utf8.encode('a'), mime: 'text/plain');
      final IncomingFile b = await tempFile('b.txt', utf8.encode('b'), mime: 'text/plain');
      phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[a, b]), shortcutDeviceId: null));
      await until(() => phone.controller.pendingSend != null);

      await phone.controller.chooseRecipient(SendToFriend(randomId()), zip: false);
      final OutboxEntry entry = (await phone.controller.store.outbox()).single;
      expect(entry.meta.mime, 'application/zip');
    });

    test('ZIP über der Höchstgröße: Meldung, Auswahl bleibt ohne Häkchen sendbar (D43)', () async {
      await phone.controller.updateSettings(
        phone.controller.node.settings.copyWith(directMaxBytes: 200),
      );
      final IncomingFile a = await tempFile('a.bin', List<int>.filled(150, 1));
      final IncomingFile b = await tempFile('b.bin', List<int>.filled(150, 2));
      await phone.controller.send(SharedFiles(<IncomingFile>[a, b]), viaSystem: false);
      final List<String> ids = phone.controller.pendingSend!.itemIds;

      await phone.controller.chooseRecipient(const SendToAll(), zip: true);
      await pumpEventQueue();
      expect(phone.messages.whereType<ZipTooLarge>().single.maxBytes, 200);
      expect(phone.controller.pendingSend!.itemIds, ids);
      expect(await phone.controller.store.outbox(), hasLength(2));

      await phone.controller.chooseRecipient(const SendToAll(), zip: false);
      expect(await phone.controller.store.outbox(), hasLength(2));
      expect(phone.controller.pendingSend, isNull);
    });

    test('Gerät im Teilen-Dialog gewählt: sendet ohne Liste (D34)', () async {
      final IncomingFile file = await tempFile('a.pdf', <int>[1]);
      phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[file]), shortcutDeviceId: mac.id));
      await until(() => phone.platform.left == 1);

      expect(phone.controller.pendingSend, isNull);
      expect(phone.platform.left, 1);
      final OutboxEntry entry = (await phone.controller.store.outbox()).single;
      expect((entry.meta.target! as SendToDevices).deviceIds, <String>[mac.id]);
    });

    test('Unbekannte oder eigene Kennung aus dem Teilen-Dialog → Liste statt Senden', () async {
      for (final String id in <String>['0' * 32, phone.id]) {
        final IncomingFile file = await tempFile('a.pdf', <int>[1]);
        phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[file]), shortcutDeviceId: id));
        await until(() => phone.controller.pendingSend != null);

        expect(phone.controller.pendingSend, isNotNull, reason: id);
        await phone.controller.cancelSend();
      }
      expect(await phone.controller.store.outbox(), isEmpty);
    });

    test('Abbrechen verwirft das Geteilte und geht zurück', () async {
      final IncomingFile file = await tempFile('a.pdf', <int>[1]);
      phone.platform.emit(ShareIntent(SharedFiles(<IncomingFile>[file]), shortcutDeviceId: null));
      await until(() => phone.controller.pendingSend != null);
      await until(() => phone.controller.view!.outbox.isNotEmpty);
      await phone.controller.cancelSend();

      expect(await phone.controller.store.outbox(), isEmpty);
      // Anzeige folgt sofort, nicht erst beim nächsten Lauf.
      expect(phone.controller.view!.outbox, isEmpty);
      expect(phone.platform.left, 1);
    });

    test('Knopf in der App: senden, aber in der App bleiben', () async {
      phone.platform.nextPickedFiles = <IncomingFile>[
        await tempFile('a.pdf', <int>[1]),
      ];
      await phone.controller.pickAndSend();
      await phone.controller.chooseRecipient(const SendToAll(), zip: false);

      expect(phone.platform.left, 0);
      expect(phone.platform.shown, 0);
      expect(await phone.controller.store.outbox(), hasLength(1));
    });

    test('Knopf: Auswahl ohne lesbare Datei wird gemeldet, Abbruch nicht', () async {
      phone.platform.nextPickedFiles = <IncomingFile>[];
      await phone.controller.pickAndSend();
      await until(() => phone.messages.isNotEmpty);
      expect(phone.messages.single, isA<PickedFilesUnreadable>());

      phone.platform.nextPickedFiles = null;
      await phone.controller.pickAndSend();
      expect(phone.messages, hasLength(1));
      expect(await phone.controller.store.outbox(), isEmpty);
    });

    test('Kachel: Zwischenablage senden; leer wird gemeldet (D28)', () async {
      phone.platform.emit(const ClipboardIntent());
      await until(() => phone.messages.isNotEmpty);
      expect(phone.messages.single, isA<ClipboardEmpty>());
      expect(
        phone.platform.shown,
        1,
        reason: 'aus der Leiste: Fenster zeigen, sonst keine Meldung',
      );
      expect(phone.platform.left, 0);

      phone.platform.clipboardContent = const SharedText('aus der Ablage');
      phone.platform.emit(const ClipboardIntent());
      await until(() => phone.platform.left == 1);
      expect(phone.platform.left, 1);

      await phone.controller.node.sync();
      await mac.controller.syncNow();
      expect(mac.platform.clipboardText, 'aus der Ablage');
    });

    test('Tipp auf „Neues Gerät"-Hinweis öffnet die Geräteliste', () async {
      phone.platform.emit(const NoticeIntent(NoticeAction.devices, itemId: null));
      await until(() => phone.messages.isNotEmpty);

      expect(phone.messages.single, isA<ShowDevices>());
    });

    test('Tipp auf „Kopieren"-Hinweis kopiert und geht zurück; fremde Kennung wird ignoriert '
        '(D12)', () async {
      await mac.controller.updateSettings(
        mac.controller.node.settings.copyWith(copyTextAutomatically: false),
      );
      await phone.controller.send(const SharedText('später'), viaSystem: false);
      await phone.controller.node.sync();
      await mac.controller.syncNow();
      final CopyOffered offer = mac.platform.noticesOf<CopyOffered>().single;
      expect(mac.platform.clipboardText, isNull);

      mac.platform.emit(const NoticeIntent(NoticeAction.copy, itemId: '../../etc'));
      // Die fremde Kennung darf nichts auslösen: gezählt wird nach dem gültigen Tipp unten.

      mac.platform.emit(NoticeIntent(NoticeAction.copy, itemId: offer.itemId));
      await until(() => mac.platform.clipboardText == 'später' && mac.platform.left > 0);
      expect(mac.platform.clipboardText, 'später');
      expect(mac.platform.left, 1);
    });

    test('App verlassen mit vollem Ausgang bittet um Fortsetzung im Hintergrund', () async {
      await phone.controller.setAppOpen(true);
      world.fake.failWhen((String method, String path) => true, times: 1000);
      await phone.controller.send(const SharedText('x'), viaSystem: false);
      await phone.controller.setAppOpen(false);

      expect(phone.platform.backgroundRequests, 1);
    });

    test('Hintergrund-Abruf des Systems holt Wartendes', () async {
      await phone.controller.send(const SharedText('im Hintergrund'), viaSystem: false);
      await phone.controller.node.sync();
      await mac.platform.runBackgroundSync();

      expect(mac.platform.clipboardText, 'im Hintergrund');
    });

    test('Zielordner wählen speichert die Kennung; Abbruch ändert nichts (D11)', () async {
      await phone.controller.chooseTargetFolder();
      expect(phone.controller.node.settings.targetFolder, isNull);

      phone.platform.nextPickedFolder = const PickedFolder(folder: 'content://x', label: 'X');
      await phone.controller.chooseTargetFolder();
      expect(phone.controller.node.settings.targetFolder, 'content://x');
      expect(phone.controller.node.settings.lastFolder, 'content://x');
      // Nächste Auswahl startet im zuletzt gewählten Ordner.
      await phone.controller.chooseTargetFolder();
      expect(phone.platform.lastPickInitial, 'content://x');
    });

    test('„Eigener Ordner" ohne Ordner fragt erst; Abbruch ändert nichts', () async {
      await phone.controller.setSavePlace(SavePlace.folder, media: false);
      expect(phone.controller.node.settings.filePlace, SavePlace.downloads);
      phone.platform.nextPickedFolder = const PickedFolder(folder: 'content://y', label: 'Y');
      await phone.controller.setSavePlace(SavePlace.folder, media: false);
      expect(phone.controller.node.settings.filePlace, SavePlace.folder);
      expect(phone.controller.node.settings.targetFolder, 'content://y');
    });

    test('Feste Adresse: erlaubte wird gemerkt, öffentliche abgelehnt (D23)', () async {
      await phone.controller.setFixedAddresses(mac.id, <String>['192.168.1.20']);
      expect(phone.controller.view!.addresses.of(mac.id).fixed, <String>['192.168.1.20']);

      expect(
        phone.controller.setFixedAddresses(mac.id, <String>['8.8.8.8']),
        throwsFormatException,
      );
    });
  });

  group('Server-Umzug (D41)', () {
    late TestWorld world;
    late FakeWebDav target;
    late App phone;
    late App mac;

    Future<App> open(String name) async {
      final Member member = await world.addMember(name, platform: DevicePlatform.android);
      final FakePlatform platform = FakePlatform(member.store.root);
      await member.identity.save(platform.secrets);
      return launch(platform, clock: world.clock);
    }

    setUp(() async {
      world = await TestWorld.start();
      target = await FakeWebDav.start();
      addTearDown(target.close);
      phone = await open('Handy');
      mac = await open('Mac');
      final GroupFile group = GroupFile(
        kdf: fastKdf(),
        check: await sealGroupCheck(mac.controller.node.identity.keys.check),
      );
      world.fake.plant(ServerPaths.groupFile, utf8.encode(jsonEncode(group.toJson())));
    });

    WebDavAccount targetAccount() =>
        WebDavAccount(baseUrl: target.baseUrl, user: 'user', password: 'pass');

    test(
      'Mac zieht um, Handy sieht den Hinweis, folgt; danach läuft alles über das Ziel',
      () async {
        await mac.controller.moveServer(targetAccount());
        expect(mac.controller.phase, AppPhase.ready);
        expect(mac.controller.node.identity.account.baseUrl, target.baseUrl);
        expect((await Identity.load(mac.platform.secrets))!.account.baseUrl, target.baseUrl);
        expect((await mac.controller.linkAccount()).baseUrl, world.baseUrl);

        await phone.controller.syncNow();
        expect(phone.controller.view!.devices!.moved!.url, target.baseUrl);

        await phone.controller.followServerMove(targetAccount());
        expect(phone.controller.node.identity.account.baseUrl, target.baseUrl);
        await phone.controller.syncNow();
        expect(phone.controller.view!.devices!.moved, isNull);
        expect(phone.controller.view!.devices!.selfApproved, isTrue);

        phone.platform.emit(const ShareIntent(SharedText('hallo'), shortcutDeviceId: null));
        await until(() => phone.platform.left == 1);
        await phone.controller.node.sync();
        await mac.controller.syncNow();
        expect(mac.platform.clipboardText, 'hallo');
        expect(world.fake.pathsUnder(ServerPaths.itemsDir), isEmpty);
      },
    );

    test('Offene eigene Sendung → kein Wechsel, Knoten läuft weiter', () async {
      await mac.controller.moveServer(targetAccount());
      phone.platform.emit(const ShareIntent(SharedText('offen'), shortcutDeviceId: null));
      await until(() => phone.platform.left == 1);

      await expectLater(
        phone.controller.followServerMove(targetAccount()),
        throwsA(isA<MoveOutboxNotEmpty>()),
      );
      expect(phone.controller.phase, AppPhase.ready);
      expect(phone.controller.node.identity.account.baseUrl, world.baseUrl);
    });
  });
}
