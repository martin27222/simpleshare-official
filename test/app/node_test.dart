// WHAT: Der Knoten im Ganzen: echte Sync-Läufe gegen den WebDAV-Nachbau, echter Direktweg über 127.0.0.1, Betriebssystem als Nachbau (PLAN §5 „Empfangen", D10–D12, D27, D29, D30, D34, R11).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/app/wifi_trust.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/ports.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';

import '../support/fake_port.dart';
import '../support/harness.dart';
import '../support/world.dart';

class Device {
  Device(this.world, this.node, this.port);

  final TestWorld world;
  final AppNode node;
  final FakePort port;
  final List<Notice> inApp = <Notice>[];

  String get id => node.identity.deviceId;

  Future<String> sendText(String text) async => (await enqueueShared(
    node.store,
    SharedText(text),
    target: const SendToAll(),
    clock: world.clock,
  )).single;

  Future<String> sendFile(
    List<int> bytes, {
    required List<Device>? to,
    String name = 'datei.bin',
    String mime = 'application/octet-stream',
    String? batchId,
    bool clipboard = false,
  }) => enqueueFile(
    node.store,
    data: Stream<List<int>>.value(bytes),
    name: name,
    mime: mime,
    batchId: batchId,
    clipboard: clipboard,
    target: to == null ? const SendToAll() : SendToDevices(to.map((Device d) => d.id).toList()),
    clock: world.clock,
  );
}

/// Wartet, bis [done] stimmt (Ereignisse des Direktwegs kommen zeitversetzt).
Future<void> eventually(bool Function() done) async {
  final DateTime end = DateTime.now().add(const Duration(seconds: 10));
  while (!done()) {
    if (DateTime.now().isAfter(end)) {
      fail('Bedingung nach 10 s nicht erfüllt');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late TestWorld world;

  setUp(() async => world = await TestWorld.start());

  Future<Device> add(
    String name, {
    DevicePlatform platform = DevicePlatform.android,
    int directPort = 0,
  }) async {
    final Member member = await world.addMember(name, platform: platform);
    final FakePort port = FakePort();
    final AppNode node = await AppNode.start(
      identity: member.identity,
      store: member.store,
      settingsStore: SettingsStore(await tempDir(), platform),
      port: port,
      secrets: MemorySecretStore(),
      policy: testPolicy,
      clock: world.clock,
      directPort: directPort,
      chunkBytes: testChunkBytes,
    );
    addTearDown(node.dispose);
    final Device device = Device(world, node, port);
    node.notices.listen(device.inApp.add);
    return device;
  }

  group('Empfangen und zustellen (über WebDAV, App geschlossen)', () {
    late Device phone;
    late Device mac;

    setUp(() async {
      phone = await add('Handy');
      mac = await add('Mac');
    });

    test(
      'Text landet in der Zwischenablage, Leeren nach 5 min, Hinweis ohne Inhalt (D12, D29)',
      () async {
        await phone.sendText('geheimer Text');
        await phone.node.sync();
        await mac.node.sync();

        expect(mac.port.clipboardText, 'geheimer Text');
        expect(mac.port.clipboardClears, <Duration>[config.clipboardClearAfter]);
        expect(mac.port.noticesOf<TextCopied>().single.sender, 'Handy');
        expect(await mac.node.store.inbox(), isEmpty);
        expect(mac.inApp, isEmpty);
      },
    );

    test('App offen: Hinweis geht an die Oberfläche, nicht ans System', () async {
      await mac.node.setAppOpen(true);
      await phone.sendText('hallo');
      await phone.node.sync();
      await mac.node.sync();

      expect(mac.port.clipboardText, 'hallo');
      expect(mac.port.notices, isEmpty);
      expect(mac.inApp.whereType<TextCopied>(), hasLength(1));
    });

    test('Datei wird mit bereinigtem Namen in Downloads gespeichert (D11, D26)', () async {
      final Uint8List data = randomBytes(3000);
      await phone.sendFile(
        data,
        to: <Device>[mac],
        name: 'ordner/../bericht.pdf',
        mime: 'application/pdf',
      );
      await phone.node.sync();
      await mac.node.sync();

      final SavedFile saved = mac.port.saved.single;
      expect((saved.name, saved.mime), ('bericht.pdf', 'application/pdf'));
      expect(saved.target, isA<SaveToDownloads>());
      expect(saved.bytes, data);
      final ItemsSaved notice = mac.port.noticesOf<ItemsSaved>().single;
      expect((notice.sender, notice.kind, notice.count), ('Handy', ItemKind.file, 1));
      expect(await mac.node.store.inbox(), isEmpty);
    });

    test('Galerie-Option gilt für Bilder, Zielordner für den Rest (D31)', () async {
      await mac.node.updateSettings(
        mac.node.settings.copyWith(
          mediaPlace: SavePlace.gallery,
          filePlace: SavePlace.folder,
          targetFolder: () => 'content://ordner',
        ),
      );
      await phone.sendFile(<int>[1], to: <Device>[mac], name: 'foto.jpg', mime: 'image/jpeg');
      await phone.sendFile(<int>[2], to: <Device>[mac], name: 'text.pdf', mime: 'application/pdf');
      await phone.node.sync();
      await mac.node.sync();

      final Map<String, SaveTarget> targets = <String, SaveTarget>{
        for (final SavedFile f in mac.port.saved) f.name: f.target,
      };
      expect(targets['foto.jpg'], isA<SaveToGallery>());
      expect((targets['text.pdf']! as SaveToFolder).folder, 'content://ordner');
    });

    test(
      '„Immer fragen": nichts wird gespeichert, bis gewählt ist; die Wahl gilt für den Stapel',
      () async {
        await mac.node.updateSettings(
          mac.node.settings.copyWith(mediaPlace: SavePlace.ask, filePlace: SavePlace.ask),
        );
        final String batch = randomId();
        await phone.sendFile(
          <int>[1],
          to: <Device>[mac],
          name: 'a.jpg',
          mime: 'image/jpeg',
          batchId: batch,
        );
        await phone.sendFile(
          <int>[2],
          to: <Device>[mac],
          name: 'b.jpg',
          mime: 'image/jpeg',
          batchId: batch,
        );
        await phone.sendFile(<int>[3], to: <Device>[mac], name: 'c.pdf', batchId: batch);
        await phone.node.sync();
        await mac.node.sync();

        expect(mac.port.saved, isEmpty);
        final List<PlaceRequested> asked = mac.port.noticesOf<PlaceRequested>();
        expect(asked.map((PlaceRequested n) => n.key).toSet(), <String>{batch});
        expect(await mac.node.waitingForPlace(), hasLength(3));

        final String photoId = (await mac.node.waitingForPlace())
            .firstWhere((InboxEntry e) => e.manifest.name == 'a.jpg')
            .manifest
            .itemId;
        await mac.node.saveChosen(photoId, const SaveToGallery());
        // Beide Bilder in die Galerie; die PDF (andere Art) wartet weiter.
        expect(mac.port.saved.map((SavedFile f) => f.name).toSet(), <String>{'a.jpg', 'b.jpg'});
        expect(
          mac.port.saved.map((SavedFile f) => f.target).whereType<SaveToGallery>(),
          hasLength(2),
        );
        final List<InboxEntry> rest = await mac.node.waitingForPlace();
        expect(rest.single.manifest.name, 'c.pdf');

        await expectLater(
          mac.node.saveChosen(rest.single.manifest.itemId, const SaveToGallery()),
          throwsArgumentError,
        );
        await mac.node.saveChosen(rest.single.manifest.itemId, const SaveToDownloads());
        expect(await mac.node.waitingForPlace(), isEmpty);
        expect(await mac.node.store.inbox(), isEmpty);
      },
    );

    test('mehrere Dateien eines Stapels: ein Hinweis, der mitzählt (D30)', () async {
      final String batch = randomId();
      await phone.sendFile(<int>[1], to: <Device>[mac], name: 'a', batchId: batch);
      await phone.sendFile(<int>[2], to: <Device>[mac], name: 'b', batchId: batch);
      await phone.node.sync();
      await mac.node.sync();

      final List<ItemsSaved> notices = mac.port.noticesOf<ItemsSaved>();
      expect(notices.map((ItemsSaved n) => n.key).toSet(), <String>{batch});
      expect(notices.map((ItemsSaved n) => n.count), <int>[1, 2]);
    });

    test('Zwischenablage-Bild wartet auf „Kopieren" (D12)', () async {
      final Uint8List image = randomBytes(500);
      final String id = await phone.sendFile(
        image,
        to: <Device>[mac],
        name: 'bild.png',
        mime: 'image/png',
        clipboard: true,
      );
      await phone.node.sync();
      await mac.node.sync();
      await mac.node.sync(); // Zweiter Lauf darf nicht erneut melden.

      final CopyOffered offer = mac.port.noticesOf<CopyOffered>().single;
      expect((offer.itemId, offer.sender, offer.kind), (id, 'Handy', ItemKind.image));
      expect(mac.port.clipboardImage, isNull);

      await mac.node.copyNow(id);
      expect(mac.port.clipboardImage, image);
      expect(mac.port.clipboardImageMime, 'image/png');
      expect(mac.port.clipboardClears, <Duration>[config.clipboardClearAfter]);
      expect(mac.port.cancelled, <String>[id]);
      expect(await mac.node.store.inbox(), isEmpty);
      await mac.node.copyNow(id); // Zweiter Tipp: nichts mehr da.
    });

    test('nicht abgeholtes „Kopieren"-Angebot verfällt nach 5 min (D29)', () async {
      final String id = await phone.sendFile(
        <int>[1, 2, 3],
        to: <Device>[mac],
        name: 'bild.png',
        mime: 'image/png',
        clipboard: true,
      );
      await phone.node.sync();
      await mac.node.sync();
      world.advance(config.clipboardClearAfter);
      await mac.node.sync();

      expect(await mac.node.store.inbox(), isEmpty);
      expect(mac.port.clipboardImage, isNull);
      expect(mac.port.cancelled, <String>[id]);
    });

    test('Text mit „automatisch kopieren" aus: anbieten statt kopieren', () async {
      await mac.node.updateSettings(mac.node.settings.copyWith(copyTextAutomatically: false));
      final String id = await phone.sendText('nur auf Wunsch');
      await phone.node.sync();
      await mac.node.sync();
      expect(mac.port.clipboardText, isNull);
      expect(mac.port.noticesOf<CopyOffered>().single.kind, ItemKind.text);

      await mac.node.copyNow(id);
      expect(mac.port.clipboardText, 'nur auf Wunsch');
    });

    test('Speichern scheitert → ein Hinweis, Element bleibt, nächster Lauf holt es nach', () async {
      mac.port.failSaves = 2;
      await phone.sendFile(<int>[7, 8], to: <Device>[mac], name: 'a.bin');
      await phone.node.sync();
      await mac.node.sync(); // Ereignis und Nachlauf scheitern.
      await mac.node.sync();

      expect(mac.port.noticesOf<SaveFailed>(), hasLength(1));
      expect(mac.port.saved.single.bytes, <int>[7, 8]);
      expect(await mac.node.store.inbox(), isEmpty);
    });
  });

  group('„An alle" (D11)', () {
    test('App zu: nur anbieten; „Herunterladen" lädt und speichert', () async {
      final Device phone = await add('Handy');
      final Device mac = await add('Mac');
      await add('Tablet');
      final String id = await phone.sendFile(<int>[1, 2, 3], to: null, name: 'an-alle.bin');
      await phone.node.sync();
      await mac.node.sync();

      final DownloadOffered offer = mac.port.noticesOf<DownloadOffered>().single;
      expect((offer.key, offer.sender, offer.count), (id, 'Handy', 1));
      expect(mac.port.saved, isEmpty);

      await mac.node.download(id);
      expect(mac.port.saved.single.bytes, <int>[1, 2, 3]);
    });

    test('App offen: wird von selbst geladen', () async {
      final Device phone = await add('Handy');
      final Device mac = await add('Mac');
      await add('Tablet');
      await mac.node.setAppOpen(true);
      await phone.sendFile(<int>[9], to: null);
      await phone.node.sync();
      await mac.node.sync();
      expect(mac.port.saved, hasLength(1));
    });
  });

  group('Empfangs-Port und Hintergrund (D27, D10, R11)', () {
    Future<bool> portOpen(String ip, int port) async {
      try {
        (await Socket.connect(ip, port, timeout: const Duration(seconds: 2))).destroy();
        return true;
      } on SocketException {
        return false;
      }
    }

    test('Android: WLAN-Port nur offen, solange die App offen ist (Voreinstellung)', () async {
      final Device phone = await add('Handy');
      expect(phone.node.receivePort, isNull);

      await phone.node.setAppOpen(true);
      final int port = phone.node.receivePort!;
      expect(await portOpen('127.0.0.1', port), isTrue);

      // Nachlauf (Voreinstellung 30 s): kurz nach dem Schließen noch wie geöffnet.
      await phone.node.setAppOpen(false);
      expect(phone.node.receivePort, port);
      expect(await portOpen('127.0.0.1', port), isTrue);

      world.advance(const Duration(seconds: config.backgroundGraceDefaultSeconds));
      await phone.node.reconcile();
      expect(phone.node.receivePort, isNull);
      expect(await portOpen('127.0.0.1', port), isFalse);
    });

    test('Nachlauf „Aus": Port schließt sofort mit der App', () async {
      final Device phone = await add('Handy');
      await phone.node.updateSettings(phone.node.settings.copyWith(backgroundGraceSeconds: 0));
      await phone.node.setAppOpen(true);
      final int port = phone.node.receivePort!;
      await phone.node.setAppOpen(false);
      expect(phone.node.receivePort, isNull);
      expect(await portOpen('127.0.0.1', port), isFalse);
    });

    test('„Im Hintergrund über WLAN empfangen": Port bleibt offen, Dienst wird verlangt', () async {
      final Device phone = await add('Handy');
      expect(phone.port.background.last.receiveService, isTrue);
      expect(phone.node.receivePort, isNull);
      await phone.node.updateSettings(
        phone.node.settings.copyWith(backgroundWifi: WifiBackground.always),
      );
      expect(phone.node.receivePort, isNotNull);
      expect(
        phone.port.background.last,
        const BackgroundPlan(pollMinutes: null, receiveService: true, readsWifiName: false),
      );

      await phone.node.updateSettings(phone.node.settings.copyWith(directReceive: false));
      expect(phone.node.receivePort, isNull);
      expect(phone.port.background.last.receiveService, isFalse);
    });

    test('„In vertrauten WLANs": Port nur im vertrauten WLAN; fremdes WLAN mit gleicher Adresse '
        'oder unlesbares Netz schließt ihn (D27)', () async {
      NetworkFacts wifi(WifiName name) => NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '127.0.0.1', transport: Transport.wifi, wifi: name),
        ],
        metered: false,
      );
      const KnownWifi home = KnownWifi('Zuhause', WifiSecurity.personal);
      final Device phone = await add('Handy');
      phone.port.facts = wifi(home);
      await phone.node.updateSettings(
        phone.node.settings.copyWith(
          backgroundWifi: WifiBackground.trusted,
          trustedWifis: withTrusted(const <TrustedWifi>[], home),
          backgroundTailnet: false,
        ),
      );
      final int port = phone.node.receivePort!;
      expect(await portOpen('127.0.0.1', port), isTrue);
      expect(phone.port.background.last.readsWifiName, isTrue);

      phone.port.facts = wifi(const KnownWifi('Zuhause', WifiSecurity.open));
      await phone.node.reconcile();
      expect(phone.node.receivePort, isNull);
      expect(await portOpen('127.0.0.1', port), isFalse);

      phone.port.facts = wifi(home);
      await phone.node.reconcile();
      expect(phone.node.receivePort, isNotNull);
      phone.port.networkThrows = const FormatException('unlesbar');
      await phone.node.reconcile();
      expect(phone.node.receivePort, isNull);

      // Programmfehler beim Abgleich: Port ebenfalls zu, Fehler kommt beim Aufrufer an.
      phone.port.networkThrows = null;
      await phone.node.reconcile();
      expect(phone.node.receivePort, isNotNull);
      phone.port.networkThrows = StateError('Fehler im Plan (Test)');
      await expectLater(phone.node.reconcile(), throwsStateError);
      expect(phone.node.receivePort, isNull);
    });

    test('Netzwechsel: Port zieht auf die neue Adresse um, im Mobilfunk ist er zu', () async {
      final Device phone = await add('Handy');
      await phone.node.setAppOpen(true);
      final int port = phone.node.receivePort!;

      phone.port.facts = const NetworkFacts(
        interfaces: <LocalInterface>[LocalInterface(ip: '127.0.0.5', transport: Transport.wifi)],
        metered: false,
      );
      await phone.node.networkChanged();
      expect(phone.node.receivePort, port);
      expect(await portOpen('127.0.0.5', port), isTrue);
      expect(await portOpen('127.0.0.1', port), isFalse);

      phone.port.facts = const NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '127.0.0.5', transport: Transport.cellular),
        ],
        metered: true,
      );
      await phone.node.networkChanged();
      expect(phone.node.receivePort, isNull);
      expect(await portOpen('127.0.0.5', port), isFalse);
    });

    test('Meldung des Systems über einen Netzwechsel löst den Abgleich aus', () async {
      final Device phone = await add('Handy');
      await phone.node.setAppOpen(true);
      phone.port.changeNetwork(NetworkFacts.none);
      await eventually(() => phone.node.receivePort == null);
    });

    test(
      'Mac: Fenster zu → WLAN-Port nur mit „Im Hintergrund über WLAN"; nie ein Dienst',
      () async {
        final Device mac = await add('Mac', platform: DevicePlatform.macos);
        expect(mac.node.receivePort, isNull);
        await mac.node.updateSettings(
          mac.node.settings.copyWith(backgroundWifi: WifiBackground.always),
        );
        expect(mac.node.receivePort, isNotNull);
        expect(
          mac.port.background.single,
          const BackgroundPlan(pollMinutes: null, receiveService: false, readsWifiName: false),
        );
      },
    );
  });

  group('Geräte im Teilen-Dialog (D34)', () {
    test(
      'alle vertrauten Geräte außer dem eigenen, nach Namen sortiert; nur bei Änderung',
      () async {
        final Device phone = await add('Handy');
        expect(phone.port.shareTargets.single, isEmpty);
        final Device mac = await add('Mac');
        final Device laptop = await add('Laptop');
        await phone.node.sync();
        await phone.node.sync();

        expect(phone.port.shareTargets, hasLength(2));
        expect(
          phone.port.shareTargets.last.map((ShareTarget t) => (t.deviceId, t.name)),
          <(String, String)>[(laptop.id, 'Laptop'), (mac.id, 'Mac')],
        );
      },
    );
  });

  group('Direktweg (D19, D22)', () {
    test('beide offen: finden sich über das Adressbuch, Datei kommt ohne Abruf an', () async {
      final Device phone = await add('Handy');
      final Device mac = await add('Mac');
      await mac.node.setAppOpen(true);
      await mac.node.searchDevices();
      await phone.node.setAppOpen(true);
      await phone.node.searchDevices();
      expect(phone.node.reachability.routes()[mac.id], isNotEmpty);

      final Uint8List data = randomBytes(5000);
      final String id = await phone.sendFile(data, to: <Device>[mac], name: 'direkt.bin');
      await phone.node.sync();
      await eventually(() => mac.port.saved.isNotEmpty);

      expect(mac.port.saved.single.bytes, data);
      expect(mac.inApp.whereType<ItemsSaved>(), hasLength(1));
      expect(world.itemExists(id), isFalse, reason: 'direkt zugestellt, nie auf dem Server');
    });

    test(
      'Mac offen, Handy öffnet später: Mac sieht das Handy erreichbar, ohne selbst zu suchen',
      () async {
        final Device phone = await add('Handy');
        final Device mac = await add('Mac', platform: DevicePlatform.macos);
        await mac.node.setAppOpen(true);
        await mac.node.searchDevices();
        expect(mac.node.reachability.routes()[phone.id] ?? const <Object>[], isEmpty);
        int macChanges = 0;
        mac.node.changes.listen((_) => macChanges++);

        await phone.node.setAppOpen(true);
        await phone.node.searchDevices();

        await eventually(
          () => (mac.node.reachability.routes()[phone.id] ?? const <Object>[]).isNotEmpty,
        );
        await eventually(() => macChanges > 0);
      },
    );
  });

  group('Zwei Profile auf einem Handy (gleiche Adresse, PLAN D27)', () {
    /// Basis, unter der alle festen Ports gerade frei sind.
    Future<int> freePorts() async {
      while (true) {
        final ServerSocket first = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final List<ServerSocket> held = <ServerSocket>[first];
        try {
          for (final int port in standardPorts(first.port).skip(1)) {
            held.add(await ServerSocket.bind(InternetAddress.loopbackIPv4, port));
          }
          return first.port;
        } on SocketException {
          continue;
        } finally {
          await Future.wait(held.map((ServerSocket s) => s.close()));
        }
      }
    }

    test(
      'Standard-Port belegt: App wieder geöffnet → Mac findet das Profil per „Prüfen"',
      () async {
        final int standard = await freePorts();
        final Device mac = await add('Mac', platform: DevicePlatform.macos);
        await mac.node.setAppOpen(true);
        // Das andere Profil empfängt im Hintergrund und hält den Standard-Port.
        final Device other = await add('Profil B', directPort: standard);
        await other.node.updateSettings(
          other.node.settings.copyWith(backgroundWifi: WifiBackground.always),
        );
        expect(other.node.receivePort, standard);
        final Device phone = await add('Profil A', directPort: standard);

        await phone.node.setAppOpen(true);
        final int first = phone.node.receivePort!;
        expect(first, standard + 1, reason: 'nächster fester Port, kein Zufall');
        await phone.node.searchDevices();
        expect(await mac.node.discovery.checkWay(phone.id, AddressKind.lan), isTrue);

        await phone.node.setAppOpen(false);
        await phone.node.setAppOpen(true);
        expect(phone.node.receivePort, first, reason: 'derselbe Port wie beim letzten Öffnen');
        await phone.node.searchDevices();
        expect(await mac.node.discovery.checkWay(phone.id, AddressKind.lan), isTrue);
      },
    );
  });

  group('Abläufe', () {
    test('zwei Wünsche während eines Laufs ergeben genau einen Folgelauf', () async {
      final Device phone = await add('Handy');
      final Future<Object> first = phone.node.sync();
      final Future<Object> second = phone.node.sync();
      final Future<Object> third = phone.node.sync();
      expect(identical(second, third), isTrue);
      expect(identical(first, second), isFalse);
      await Future.wait(<Future<Object>>[first, second, third]);
    });

    test('Tagescheck läuft einmal und wird gemerkt (D18)', () async {
      final Device phone = await add('Handy');
      expect(await phone.node.settingsStore.lastDailyCheck(), isNull);
      await phone.node.sync();
      final DateTime? first = await phone.node.settingsStore.lastDailyCheck();
      expect(first, world.clock());
      world.advance(const Duration(hours: 1));
      await phone.node.sync();
      expect(await phone.node.settingsStore.lastDailyCheck(), first);
    });
  });
}
