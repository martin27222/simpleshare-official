// WHAT: Reine Regeln der App-Schicht: Einstellungen, Netz → Empfangs-Adressen, Laufplan, Zustellung, Empfänger-Vorgabe (PLAN D6, D9–D12, D26, D27, D29, D31, D34, R11).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/delivery.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/plan.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

import '../support/harness.dart';
import '../support/manifests.dart';

const PeerPolicy live = PeerPolicy(allowLoopback: false);
final AppSettings android = AppSettings.defaults(DevicePlatform.android);

void main() {
  group('Einstellungen', () {
    test('Voreinstellungen laut Plan', () {
      expect(android.directReceive, isTrue);
      expect(android.backgroundWifi, WifiBackground.never);
      expect(android.trustedWifis, isEmpty);
      expect(android.trustOwnHotspot, isFalse);
      expect(android.backgroundTailnet, isTrue);
      expect(android.backgroundGraceSeconds, 30);
      expect(android.clipboardTtlSeconds, 120);
      expect(android.sendTtlSeconds, 600);
      expect(android.uploadWaitSeconds, 3600);
      expect(android.pollMinutes, isNull);
      expect(android.largeAskBytes, config.largeAskBytesDefault);
      expect(android.copyTextAutomatically, isTrue);
      expect(android.offerImageCopy, isTrue);
      expect(android.mediaPlace, SavePlace.downloads);
      expect(android.filePlace, SavePlace.downloads);
      expect(android.lastFolder, isNull);
      expect(android.showHistory, isTrue);
      expect(android.textAsksRecipient, isFalse);
      expect(android.targetFolder, isNull);
      expect(android.showCheckButtons, isTrue);
      expect(AppSettings.defaults(DevicePlatform.macos).pollMinutes, isNull);
    });

    test('speichern und laden; ohne Datei gelten die Voreinstellungen', () async {
      final SettingsStore store = SettingsStore(await tempDir(), DevicePlatform.android);
      expect((await store.load()).toJson(), android.toJson());
      final AppSettings changed = android.copyWith(
        backgroundWifi: WifiBackground.always,
        backgroundTailnet: false,
        backgroundGraceSeconds: 120,
        clipboardTtlSeconds: 300,
        sendTtlSeconds: 86400,
        uploadWaitSeconds: 600,
        pollMinutes: () => null,
        targetFolder: () => 'content://ordner',
      );
      await store.save(changed);
      expect((await store.load()).toJson(), changed.toJson());
      expect(changed.copyWith(mediaPlace: SavePlace.gallery).pollMinutes, isNull);
      expect(changed.copyWith(targetFolder: () => null).targetFolder, isNull);
    });

    test(
      'alte Datei mit „Im Hintergrund empfangen" → neue Voreinstellungen (WLAN aus, Tailscale an)',
      () {
        final Map<String, Object?> old = android.toJson()
          ..remove('backgroundWifi')
          ..remove('wifiBackground')
          ..remove('backgroundTailnet')
          ..['backgroundReceive'] = true;
        final AppSettings loaded = AppSettings.fromJson(old, DevicePlatform.android);
        expect(loaded.backgroundWifi, WifiBackground.never);
        expect(loaded.backgroundTailnet, isTrue);
      },
    );

    test(
      'alte Datei mit „Über 30 MB nur im WLAN" → Grenze 200 MB; unzulässige Grenze fällt auf',
      () {
        final Map<String, Object?> old = android.toJson()
          ..remove('largeAskBytes')
          ..['largeOnlyOnWifi'] = false;
        expect(
          AppSettings.fromJson(old, DevicePlatform.android).largeAskBytes,
          config.largeAskBytesDefault,
        );
        expect(
          () => AppSettings.fromJson(<String, Object?>{
            ...android.toJson(),
            'largeAskBytes': 123,
          }, DevicePlatform.android),
          throwsFormatException,
        );
      },
    );

    test('Datei ohne Größengrenzen → 10 GB direkt, 1 GB WebDAV; unzulässiger Wert fällt auf', () {
      final Map<String, Object?> old = android.toJson()
        ..remove('directMaxBytes')
        ..remove('webdavMaxBytes');
      final AppSettings loaded = AppSettings.fromJson(old, DevicePlatform.android);
      expect(
        (loaded.directMaxBytes, loaded.webdavMaxBytes),
        (config.directMaxBytesDefault, config.webdavMaxBytesDefault),
      );
      expect(
        () => AppSettings.fromJson(<String, Object?>{
          ...android.toJson(),
          'webdavMaxBytes': 123,
        }, DevicePlatform.android),
        throwsFormatException,
      );
    });

    test('kaputte oder unzulässige Datei fällt auf', () async {
      final Directory dir = await tempDir();
      final SettingsStore store = SettingsStore(dir, DevicePlatform.android);
      await File('${dir.path}/settings.json').writeAsString('{"directReceive": "ja"}');
      await expectLater(store.load(), throwsFormatException);
      await File('${dir.path}/settings.json').writeAsString('nicht json');
      await expectLater(store.load(), throwsFormatException);
      expect(
        () => AppSettings.fromJson(<String, Object?>{
          ...android.toJson(),
          'pollMinutes': 7,
        }, DevicePlatform.android),
        throwsFormatException,
      );
    });

    test('Datei bis v0.1.14 (Galerie ja/nein + Zielordner) wird übernommen', () {
      Map<String, Object?> old({required bool gallery, String? folder}) =>
          <String, Object?>{...android.toJson(), 'imagesToGallery': gallery, 'targetFolder': folder}
            ..remove('mediaPlace')
            ..remove('filePlace');
      AppSettings read(Map<String, Object?> json) =>
          AppSettings.fromJson(json, DevicePlatform.android);
      final AppSettings plain = read(old(gallery: false));
      expect((plain.mediaPlace, plain.filePlace), (SavePlace.downloads, SavePlace.downloads));
      final AppSettings both = read(old(gallery: true, folder: 'content://o'));
      expect((both.mediaPlace, both.filePlace), (SavePlace.gallery, SavePlace.folder));
      final AppSettings folder = read(old(gallery: false, folder: 'content://o'));
      expect((folder.mediaPlace, folder.filePlace), (SavePlace.folder, SavePlace.folder));
    });

    test('unzulässig: Galerie für Dateien; eigener Ordner ohne Ordner', () {
      expect(
        () => AppSettings.fromJson(<String, Object?>{
          ...android.toJson(),
          'filePlace': 'gallery',
        }, DevicePlatform.android),
        throwsFormatException,
      );
      expect(
        () => AppSettings.fromJson(<String, Object?>{
          ...android.toJson(),
          'mediaPlace': 'folder',
        }, DevicePlatform.android),
        throwsFormatException,
      );
    });

    test('Datei aus v0.1.12 ohne „Prüfen"-Schalter: Knöpfe sind an; Wert wird gespeichert', () {
      final Map<String, Object?> old = android.toJson()..remove('showCheckButtons');
      expect(AppSettings.fromJson(old, DevicePlatform.android).showCheckButtons, isTrue);
      final AppSettings off = android.copyWith(showCheckButtons: false);
      expect(AppSettings.fromJson(off.toJson(), DevicePlatform.android).showCheckButtons, isFalse);
    });

    test('Tagescheck wird gemerkt', () async {
      final SettingsStore store = SettingsStore(await tempDir(), DevicePlatform.android);
      expect(await store.lastDailyCheck(), isNull);
      await store.saveDailyCheck(DateTime.utc(2026, 12, 3, 4));
      expect(await store.lastDailyCheck(), DateTime.utc(2026, 12, 3, 4));
    });
  });

  group('Eigene Adressen des Direktwegs: Erlaubt-Liste (D26, R11)', () {
    List<String> addresses(List<LocalInterface> interfaces, {PeerPolicy policy = live}) =>
        allowedOwnAddresses(interfaces, policy).map((InternetAddress a) => a.address).toList();

    test('WLAN und Kabel: nur LAN-Bereiche', () {
      expect(
        addresses(const <LocalInterface>[
          LocalInterface(ip: '192.168.1.20', transport: Transport.wifi),
          LocalInterface(ip: '10.0.0.7', transport: Transport.ethernet),
          LocalInterface(ip: '8.8.8.8', transport: Transport.wifi),
          LocalInterface(ip: '100.70.1.1', transport: Transport.wifi),
          LocalInterface(ip: 'fe80::1', transport: Transport.wifi),
          LocalInterface(ip: 'unsinn', transport: Transport.wifi),
        ]),
        <String>['10.0.0.7', '192.168.1.20'],
      );
    });

    test('VPN: nur der Tailscale-Bereich', () {
      expect(
        addresses(const <LocalInterface>[
          LocalInterface(ip: '100.101.102.103', transport: Transport.vpn),
          LocalInterface(ip: '10.8.0.2', transport: Transport.vpn),
        ]),
        <String>['100.101.102.103'],
      );
    });

    test('Mobilfunk: nie – auch nicht mit Adresse aus 100.64/10 oder einem LAN-Bereich', () {
      expect(
        addresses(const <LocalInterface>[
          LocalInterface(ip: '100.72.3.4', transport: Transport.cellular),
          LocalInterface(ip: '10.20.30.40', transport: Transport.cellular),
          LocalInterface(ip: '192.168.5.5', transport: Transport.other),
        ]),
        isEmpty,
      );
    });

    test('Eigener Hotspot (H8): wie WLAN, nur LAN-Bereiche', () {
      expect(
        addresses(const <LocalInterface>[
          LocalInterface(ip: '192.168.43.1', transport: Transport.hotspot),
          LocalInterface(ip: '100.72.3.4', transport: Transport.hotspot),
          LocalInterface(ip: '8.8.8.8', transport: Transport.hotspot),
        ]),
        <String>['192.168.43.1'],
      );
    });

    test('Loopback nur mit Test-Regel; Doppelte fallen weg', () {
      const List<LocalInterface> loop = <LocalInterface>[
        LocalInterface(ip: '127.0.0.1', transport: Transport.wifi),
        LocalInterface(ip: '127.0.0.1', transport: Transport.ethernet),
      ];
      expect(addresses(loop), isEmpty);
      expect(addresses(loop, policy: const PeerPolicy(allowLoopback: true)), <String>['127.0.0.1']);
    });
  });

  group('Laufplan', () {
    final DateTime now = DateTime.utc(2026, 12, 6, 10);
    const NetworkFacts wifi = NetworkFacts(
      interfaces: <LocalInterface>[LocalInterface(ip: '192.168.1.20', transport: Transport.wifi)],
      metered: false,
    );
    const NetworkFacts both = NetworkFacts(
      interfaces: <LocalInterface>[
        LocalInterface(ip: '192.168.1.20', transport: Transport.wifi),
        LocalInterface(ip: '100.70.1.1', transport: Transport.vpn),
      ],
      metered: false,
    );
    const NetworkFacts mobile = NetworkFacts(
      interfaces: <LocalInterface>[LocalInterface(ip: '100.72.3.4', transport: Transport.cellular)],
      metered: true,
    );

    RunPlan plan(
      AppSettings settings, {
      required bool appOpen,
      NetworkFacts network = wifi,
      DevicePlatform platform = DevicePlatform.android,
      DateTime? closedAt,
    }) => runPlan(
      settings: settings,
      network: network,
      policy: live,
      platform: platform,
      appOpen: appOpen,
      closedAt: closedAt,
      now: now,
    );

    test('Nachlauf: kurz nach dem Schließen Port wie bei offener App, danach zu (D27)', () {
      List<String> bound(RunPlan p) =>
          p.bindAddresses.map((InternetAddress a) => a.address).toList();
      final DateTime closed = now.subtract(const Duration(seconds: 29));
      final RunPlan during = plan(android, appOpen: false, network: both, closedAt: closed);
      expect(bound(during), <String>['100.70.1.1', '192.168.1.20']);
      expect(during.recheckAt, closed.add(const Duration(seconds: 30)));
      // WHY: Abruf-Takt folgt sofort dem echten Zustand.
      expect(during.pollEvery, isNull);

      final DateTime old = now.subtract(const Duration(seconds: 30));
      final RunPlan after = plan(android, appOpen: false, network: both, closedAt: old);
      expect(bound(after), <String>['100.70.1.1']);
      expect(after.recheckAt, isNull);

      final AppSettings none = android.copyWith(backgroundGraceSeconds: 0);
      expect(bound(plan(none, appOpen: false, network: both, closedAt: now)), <String>[
        '100.70.1.1',
      ]);
      expect(plan(android, appOpen: true, network: both, closedAt: closed).recheckAt, isNull);
    });

    test('Android, App offen: Port in WLAN und Tailnet offen, Abruf alle 5 s durch die App', () {
      final RunPlan p = plan(android, appOpen: true, network: both);
      expect(p.bindAddresses.map((InternetAddress a) => a.address), <String>[
        '100.70.1.1',
        '192.168.1.20',
      ]);
      expect(p.pollEvery, config.androidForegroundPoll);
      expect(
        p.background,
        const BackgroundPlan(pollMinutes: null, receiveService: true, readsWifiName: false),
      );
      expect(p.askAbove, isNull);
    });

    test('Android, App zu, Voreinstellung: nur Tailnet offen, Dienst läuft (D27)', () {
      final RunPlan p = plan(android, appOpen: false, network: both);
      expect(p.bindAddresses.map((InternetAddress a) => a.address), <String>['100.70.1.1']);
      expect(p.ownAddresses, hasLength(2));
      expect(p.pollEvery, isNull);
      expect(
        p.background,
        const BackgroundPlan(pollMinutes: null, receiveService: true, readsWifiName: false),
      );
    });

    test('Android, App zu: Schalter WLAN/Tailscale wirken je Netz', () {
      List<String> bound(AppSettings s) => plan(
        s,
        appOpen: false,
        network: both,
      ).bindAddresses.map((InternetAddress a) => a.address).toList();
      expect(bound(android.copyWith(backgroundWifi: WifiBackground.always)), <String>[
        '100.70.1.1',
        '192.168.1.20',
      ]);
      expect(
        bound(android.copyWith(backgroundWifi: WifiBackground.always, backgroundTailnet: false)),
        <String>['192.168.1.20'],
      );
      final AppSettings none = android.copyWith(backgroundTailnet: false);
      expect(bound(none), isEmpty);
      expect(plan(none, appOpen: false).background.receiveService, isFalse);
      expect(plan(none, appOpen: true, network: both).bindAddresses, hasLength(2));
    });

    test('Hotspot zählt für den Hintergrund-Schalter wie WLAN (H9)', () {
      const NetworkFacts hotspot = NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '192.168.43.1', transport: Transport.hotspot),
          LocalInterface(ip: '100.72.3.4', transport: Transport.cellular),
        ],
        metered: true,
      );
      List<String> bound(AppSettings s, {required bool appOpen}) => plan(
        s,
        appOpen: appOpen,
        network: hotspot,
      ).bindAddresses.map((InternetAddress a) => a.address).toList();
      expect(bound(android, appOpen: true), <String>['192.168.43.1']);
      expect(bound(android, appOpen: false), isEmpty);
      expect(
        bound(android.copyWith(backgroundWifi: WifiBackground.always), appOpen: false),
        <String>['192.168.43.1'],
      );
    });

    test('Direktempfang aus: Port immer zu, kein Dienst', () {
      final AppSettings off = android.copyWith(
        directReceive: false,
        backgroundWifi: WifiBackground.always,
      );
      expect(plan(off, appOpen: true, network: both).bindAddresses, isEmpty);
      expect(plan(off, appOpen: false).background.receiveService, isFalse);
    });

    test('Abruf „Aus": System ruft nicht ab; bei offener App trotzdem alle 5 s', () {
      final AppSettings off = android.copyWith(pollMinutes: () => null);
      expect(plan(off, appOpen: false).background.pollMinutes, isNull);
      expect(plan(off, appOpen: true).pollEvery, config.androidForegroundPoll);
    });

    test('Mobilfunk: Port zu, eingestellte Größengrenze gilt (D9)', () {
      expect(plan(android, appOpen: true, network: mobile).bindAddresses, isEmpty);
      expect(plan(android, appOpen: true, network: mobile).askAbove, config.largeAskBytesDefault);
      final AppSettings small = android.copyWith(largeAskBytes: config.largeAskBytesChoices.first);
      expect(
        plan(small, appOpen: true, network: mobile).askAbove,
        config.largeAskBytesChoices.first,
      );
    });

    test('Mac/Linux: gleiche Schalter, kein Dienst; Abruf im eingestellten Takt', () {
      final AppSettings mac = AppSettings.defaults(DevicePlatform.macos)
          .copyWith(pollMinutes: () => 5);
      final RunPlan p = plan(mac, appOpen: false, network: both, platform: DevicePlatform.macos);
      expect(p.bindAddresses.map((InternetAddress a) => a.address), <String>['100.70.1.1']);
      expect(p.pollEvery, const Duration(minutes: 5));
      expect(
        p.background,
        const BackgroundPlan(pollMinutes: null, receiveService: false, readsWifiName: false),
      );
    });
  });

  group('Zustellung', () {
    test('Zwischenablage-Text und -Link: sofort kopieren; abgeschaltet → anbieten (D12)', () {
      for (final ItemKind kind in <ItemKind>[ItemKind.text, ItemKind.link]) {
        final Manifest m = manifest(kind: kind, clipboard: true, name: '', mime: 'text/plain');
        expect(deliveryFor(m, android, autoCopy: true), isA<CopyText>());
        // Freund mit „Immer annehmen“: nie ungefragt in die Zwischenablage.
        expect(deliveryFor(m, android, autoCopy: false), isA<OfferCopy>());
        expect(
          deliveryFor(m, android.copyWith(copyTextAutomatically: false), autoCopy: true),
          isA<OfferCopy>(),
        );
      }
    });

    test('sehr großer Text wird gespeichert statt kopiert', () {
      final Manifest m = manifest(
        kind: ItemKind.text,
        clipboard: true,
        name: '',
        mime: 'text/plain',
        size: config.clipboardMaxTextBytes + 1,
      );
      final Delivery delivery = deliveryFor(m, android, autoCopy: true);
      expect(delivery, isA<SaveAs>());
      expect((delivery as SaveAs).name, textFileName);
      expect(delivery.target, isA<SaveToDownloads>());
    });

    test('Zwischenablage-Bild: anbieten; abgeschaltet → wie ein Bild speichern (D12)', () {
      final Manifest m = manifest(
        kind: ItemKind.image,
        clipboard: true,
        name: 'bild.png',
        mime: 'image/png',
      );
      expect(deliveryFor(m, android, autoCopy: true), isA<OfferCopy>());
      expect(
        deliveryFor(m, android.copyWith(offerImageCopy: false), autoCopy: true),
        isA<SaveAs>(),
      );
      // Linux/Windows: kein Bild in die Zwischenablage → speichern, auch mit alter Einstellung.
      for (final DevicePlatform d in <DevicePlatform>[
        DevicePlatform.linux,
        DevicePlatform.windows,
      ]) {
        final Map<String, Object?> old = AppSettings.defaults(DevicePlatform.macos).toJson();
        for (final AppSettings x in <AppSettings>[
          AppSettings.defaults(d),
          AppSettings.fromJson(old, d),
        ]) {
          expect(deliveryFor(m, x, autoCopy: true), isA<SaveAs>(), reason: d.name);
        }
      }
    });

    test('Datei: Downloads, gewählter Ordner, Galerie nur für Bilder/Videos (D11, D31)', () {
      final Manifest pdf = manifest();
      final Manifest photo = manifest(kind: ItemKind.image, name: 'foto.jpg', mime: 'image/jpeg');
      final Manifest video = manifest(name: 'film.mp4', mime: 'video/mp4');
      final AppSettings folder = android.copyWith(
        targetFolder: () => 'content://ordner',
        mediaPlace: SavePlace.folder,
        filePlace: SavePlace.folder,
      );
      final AppSettings gallery = folder.copyWith(mediaPlace: SavePlace.gallery);

      expect((deliveryFor(pdf, android, autoCopy: true) as SaveAs).target, isA<SaveToDownloads>());
      expect(
        ((deliveryFor(pdf, folder, autoCopy: true) as SaveAs).target as SaveToFolder).folder,
        'content://ordner',
      );
      expect((deliveryFor(photo, folder, autoCopy: true) as SaveAs).target, isA<SaveToFolder>());
      expect((deliveryFor(photo, gallery, autoCopy: true) as SaveAs).target, isA<SaveToGallery>());
      expect((deliveryFor(video, gallery, autoCopy: true) as SaveAs).target, isA<SaveToGallery>());
      expect((deliveryFor(pdf, gallery, autoCopy: true) as SaveAs).target, isA<SaveToFolder>());
    });

    test('„Immer fragen": Wahl je Art; zuletzt gewählter Ordner erscheint, sobald es ihn gibt', () {
      final Manifest pdf = manifest();
      final Manifest photo = manifest(kind: ItemKind.image, name: 'foto.jpg', mime: 'image/jpeg');
      final AppSettings ask = android.copyWith(mediaPlace: SavePlace.ask, filePlace: SavePlace.ask);
      expect(deliveryFor(photo, ask, autoCopy: true), isA<AskPlace>());
      List<Type> choices(AppSettings s, {required bool gallery}) =>
          placeChoices(s, gallery: gallery).map((SaveTarget t) => t.runtimeType).toList();
      expect(choices(ask, gallery: true), <Type>[SaveToGallery, SaveToDownloads]);
      expect(choices(ask, gallery: false), <Type>[SaveToDownloads]);
      final AppSettings used = ask.copyWith(lastFolder: () => 'content://zuletzt');
      expect(choices(used, gallery: false), <Type>[SaveToDownloads, SaveToFolder]);
      expect((placeChoices(used, gallery: false).last as SaveToFolder).folder, 'content://zuletzt');
      // Galerie gibt es nur auf Android.
      expect(hasGallery(DevicePlatform.android), isTrue);
      expect(hasGallery(DevicePlatform.macos), isFalse);
      expect(mediaPlaces(DevicePlatform.macos), isNot(contains(SavePlace.gallery)));
      expect(
        () => AppSettings.fromJson(<String, Object?>{
          ...AppSettings.defaults(DevicePlatform.macos).toJson(),
          'mediaPlace': 'gallery',
        }, DevicePlatform.macos),
        throwsFormatException,
      );
      expect((deliveryFor(pdf, ask, autoCopy: true) as AskPlace).name, 'bericht.pdf');
      // Nur die eine Art fragt.
      expect(
        deliveryFor(pdf, android.copyWith(mediaPlace: SavePlace.ask), autoCopy: true),
        isA<SaveAs>(),
      );
    });

    test('Dateiname bestimmt nie den Speicherort (D26)', () {
      final Delivery delivery = deliveryFor(
        manifest(name: '../../etc/passwd'),
        android,
        autoCopy: true,
      );
      expect((delivery as SaveAs).name, 'passwd');
    });

    test('„Kopieren"-Angebot verfällt 5 min nach dem Empfang (D29)', () {
      final DateTime receivedAt = DateTime.utc(2026, 12, 3, 10);
      final InboxEntry entry = InboxEntry(
        manifest: manifest(kind: ItemKind.image, clipboard: true),
        status: InboxStatus.acked,
        userRequested: false,
        doneChunks: const <int>{0},
        receivedAt: receivedAt,
        directAt: null,
        transfer: null,
        friendId: null,
      );
      expect(
        copyOfferExpired(receivedAt, receivedAt.add(const Duration(minutes: 4, seconds: 59))),
        isFalse,
      );
      expect(copyOfferExpired(receivedAt, receivedAt.add(const Duration(minutes: 5))), isTrue);
      expect(copyOfferExpired(null, receivedAt), isFalse);
      // Frage „Annehmen“ (Freunde) verfällt erst nach einem Tag.
      expect(acceptWaitExpired(entry, receivedAt.add(const Duration(hours: 23))), isFalse);
      expect(acceptWaitExpired(entry, receivedAt.add(const Duration(hours: 24))), isTrue);
    });

    test('Hinweis-Schlüssel: Stapel teilen sich einen (D30)', () {
      final String batch = randomId();
      expect(noticeKey(manifest(batchId: batch)), batch);
      final Manifest single = manifest();
      expect(noticeKey(single), single.itemId);
    });
  });

  group('Teilen: Empfänger-Vorgabe und Outbox', () {
    const SharedFiles files = SharedFiles(<IncomingFile>[]);
    const SharedFiles clipImage = SharedFiles(<IncomingFile>[], fromClipboard: true);
    const SharedText text = SharedText('hallo');
    final AppSettings asks = android.copyWith(textAsksRecipient: true);

    test('Dateien: Liste zeigen.  Text und Zwischenablage: an alle (D6)', () {
      expect(presetTarget(files, android, shortcutDeviceId: null), isNull);
      expect(presetTarget(text, android, shortcutDeviceId: null), isA<SendToAll>());
      expect(presetTarget(clipImage, android, shortcutDeviceId: null), isA<SendToAll>());
    });

    test('Einstellung „Liste zeigen" gilt für Text und Zwischenablage', () {
      expect(presetTarget(text, asks, shortcutDeviceId: null), isNull);
      expect(presetTarget(clipImage, asks, shortcutDeviceId: null), isNull);
    });

    test('Gerät im Teilen-Dialog gewählt → genau dieses Gerät (D34)', () {
      final String device = randomId();
      for (final Shared shared in <Shared>[files, text]) {
        final SendTarget? target = presetTarget(shared, asks, shortcutDeviceId: device);
        expect((target! as SendToDevices).deviceIds, <String>[device]);
      }
    });

    Future<IncomingFile> incoming(Directory dir, String name, String? mime) async {
      final File file = File('${dir.path}/${randomId()}');
      await file.writeAsString('Inhalt von $name');
      return IncomingFile(path: file.path, name: name, mime: mime);
    }

    test('mehrere Dateien: je ein Element, gemeinsamer Stapel, Zwischenkopien weg (D30)', () async {
      final LocalStore store = await tempStore();
      final Directory dir = await tempDir();
      final List<IncomingFile> list = <IncomingFile>[
        await incoming(dir, 'a.jpg', 'image/jpeg'),
        await incoming(dir, '../b.bin', null),
      ];
      final List<String> ids = await enqueueShared(store, SharedFiles(list), target: null);
      final List<OutboxEntry> outbox = await store.outbox();
      expect(outbox.map((OutboxEntry e) => e.meta.id).toSet(), ids.toSet());
      expect(outbox.map((OutboxEntry e) => e.meta.batchId).toSet(), hasLength(1));
      expect(outbox.first.meta.batchId, isNotNull);
      final OutboxMeta a = (await store.outboxEntry(ids[0]))!.meta;
      final OutboxMeta b = (await store.outboxEntry(ids[1]))!.meta;
      expect((a.kind, a.name, a.mime, a.target), (ItemKind.image, 'a.jpg', 'image/jpeg', null));
      expect((b.kind, b.name, b.mime), (ItemKind.file, 'b.bin', unknownMime));
      expect(await store.outboxPayload(ids[0]).readAsString(), 'Inhalt von a.jpg');
      expect(list.every((IncomingFile f) => !File(f.path).existsSync()), isTrue);
    });

    test('zu große Datei wird vor dem Kopieren abgelehnt, die übrigen bleiben (D8)', () async {
      final Directory dir = await tempDir();
      final IncomingFile small = await incoming(dir, 'a.jpg', 'image/jpeg');
      final IncomingFile big = await incoming(dir, 'film.mp4', 'video/mp4');
      // WHY kleine Grenze: die Grenze ist ein Parameter (Einstellung), echte GB sind unnötig.
      final int limit = File(small.path).lengthSync();
      await File(big.path).writeAsString('deutlich mehr Inhalt als die kleine Datei');

      final ({Shared? rest, List<String> tooLarge}) r = await dropTooLarge(
        SharedFiles(<IncomingFile>[small, big]),
        limit,
      );
      expect(r.tooLarge, <String>['film.mp4']);
      expect((r.rest! as SharedFiles).files.map((IncomingFile f) => f.name), <String>['a.jpg']);
      expect(File(big.path).existsSync(), isFalse);

      final ({Shared? rest, List<String> tooLarge}) none = await dropTooLarge(
        SharedFiles(<IncomingFile>[await incoming(dir, 'b.bin', null)]),
        config.maxItemBytes,
      );
      expect(none.tooLarge, isEmpty);
    });

    test('eine Datei: kein Stapel.  Text: Zwischenablage-Element', () async {
      final LocalStore store = await tempStore();
      final IncomingFile one = await incoming(await tempDir(), 'x.pdf', 'application/pdf');
      final String fileId = (await enqueueShared(
        store,
        SharedFiles(<IncomingFile>[one]),
        target: null,
      )).single;
      final String textId = (await enqueueShared(store, text, target: const SendToAll())).single;
      expect((await store.outboxEntry(fileId))!.meta.batchId, isNull);
      final OutboxMeta meta = (await store.outboxEntry(textId))!.meta;
      expect((meta.kind, meta.clipboard), (ItemKind.text, true));
      expect(meta.target, isA<SendToAll>());
    });

    test('Liste ohne Auswahl geschlossen → Elemente ohne Empfänger verschwinden', () async {
      final LocalStore store = await tempStore();
      final Directory dir = await tempDir();
      final String open = (await enqueueShared(
        store,
        SharedFiles(<IncomingFile>[await incoming(dir, 'a', null)]),
        target: null,
      )).single;
      final String sent = (await enqueueShared(store, text, target: const SendToAll())).single;
      await discardUnsent(store, <String>[open, sent]);
      expect((await store.outbox()).map((OutboxEntry e) => e.meta.id), <String>[sent]);
    });
  });
}
