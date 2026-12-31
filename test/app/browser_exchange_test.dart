// WHAT: Austausch mit dem Browser in der App: Grenzen, Typ nur aus der Endung, Speicherort.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/browser_exchange.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/browser/browser_server.dart';
import 'package:simpleshare/core/browser/net_path.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/protocol/models.dart';

import '../support/browser_client.dart';
import '../support/fake_port.dart';
import '../support/world.dart';

const BrowserPage page = BrowserPage(html: 'h', script: 's', wire: 'w', cipher: 'a', style: 'c');

const NetworkFacts mobile = NetworkFacts(
  interfaces: <LocalInterface>[LocalInterface(ip: '100.72.3.4', transport: Transport.cellular)],
  metered: true,
);

NetworkFacts withHotspot(String ip, [NetworkFacts base = mobile]) => NetworkFacts(
  interfaces: <LocalInterface>[
    ...base.interfaces,
    LocalInterface(ip: ip, transport: Transport.hotspot, prefixLength: 24),
  ],
  metered: true,
);

/// WLAN auf 127.0.0.1 (Test-Regel erlaubt Loopback).
const NetworkFacts wifi = NetworkFacts(
  interfaces: <LocalInterface>[
    LocalInterface(ip: '127.0.0.1', transport: Transport.wifi, prefixLength: 8),
  ],
  metered: false,
);

void main() {
  group('Reine Regeln', () {
    test('Grenze für Browser: Namen der zu großen Dateien', () {
      const List<OfferedFile> files = <OfferedFile>[
        OfferedFile(path: 'a', name: 'klein', size: 10),
        OfferedFile(path: 'b', name: 'groß', size: 11),
      ];
      expect(tooLargeForBrowser(files, 10), <String>['groß']);
      expect(tooLargeForBrowser(files, 11), isEmpty);
    });

    test('Typ nur aus der Endung, nie aus Angaben des Browsers', () {
      expect(browserMime('Foto.JPG'), 'image/jpeg');
      expect(browserMime('clip.mov'), 'video/quicktime');
      expect(browserMime('a.heic'), 'image/heic');
      expect(browserMime('virus.exe'), 'application/octet-stream');
      expect(browserMime('ohne'), 'application/octet-stream');
    });

    test('Speicherort: wie Einstellung, „Immer fragen" → Downloads', () {
      final AppSettings s = AppSettings.defaults(DevicePlatform.android);
      expect(
        browserSaveTarget('image/png', s.copyWith(mediaPlace: SavePlace.gallery)),
        isA<SaveToGallery>(),
      );
      expect(
        browserSaveTarget('image/png', s.copyWith(mediaPlace: SavePlace.ask)),
        isA<SaveToDownloads>(),
      );
      expect(
        browserSaveTarget(
          'application/pdf',
          s.copyWith(filePlace: SavePlace.folder, targetFolder: () => 'ordner'),
        ),
        isA<SaveToFolder>(),
      );
    });

    test('WLAN-QR nach Standard, Sonderzeichen maskiert (H2)', () {
      expect(wifiQr(ssid: r'Ab;c', passphrase: r'p\:"x'), r'WIFI:T:WPA;S:Ab\;c;P:p\\\:\"x;;');
    });
  });

  group('Ablauf', () {
    late Directory dir;
    late FakePlatform platform;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('exchange');
      platform = FakePlatform(dir)..facts = mobile;
    });
    tearDown(() async => dir.delete(recursive: true));

    BrowserExchange exchange(ExchangeMode mode, {AppSettings? settings}) => BrowserExchange(
      platform: platform,
      policy: testPolicy,
      page: page,
      settings: settings ?? AppSettings.defaults(DevicePlatform.android),
      mode: mode,
      addressWait: const Duration(milliseconds: 300),
    );

    Future<void> until(bool Function() done) async {
      while (!done()) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test('WLAN zuerst: kein Hotspot; Rückfrage → gespeichert', () async {
      platform.facts = wifi;
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      final ExchangeOpen open = x.state as ExchangeOpen;
      expect(open.way, NetWay.wifi);
      expect(open.hotspot, isNull);
      expect(open.url.host, '127.0.0.1');
      expect(open.url.fragment, hasLength(43));
      expect(platform.hotspotStops, 0);

      final BrowserClient c = BrowserClient(open.url);
      final Future<Reply> announced = c.announce(<String, Object?>{
        'sender': 'Max',
        'files': <Object?>[
          <String, Object?>{'name': 'bild.png', 'size': 2},
        ],
      });
      await until(() => (x.state as ExchangeOpen).asking != null);
      expect((x.state as ExchangeOpen).asking?.sender, 'Max');
      x.answer(yes: true);
      expect((await announced).status, 204);
      expect((await c.put(0, 0, <int>[1, 2], last: true)).status, 204);
      await x.ended;
      final ExchangeFinished done = x.state as ExchangeFinished;
      expect((done.result as ExchangeReceived).fileCount, 1);
      expect(platform.saved.single.name, 'bild.png');
      expect(platform.saved.single.mime, 'image/png');
    });

    test('Kein WLAN: gleich Hotspot; Hotspot aus nach dem Ergebnis', () async {
      platform.nextHotspot = const HotspotUp(ssid: 'DIRECT-ab', passphrase: 'geheim123');
      platform.hotspotFacts = withHotspot('127.0.0.1');
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      final ExchangeOpen open = x.state as ExchangeOpen;
      expect(open.way, NetWay.hotspot);
      expect(open.hotspot!.ssid, 'DIRECT-ab');
      expect(open.hotspot!.passphrase, 'geheim123');
      final BrowserClient c = BrowserClient(open.url);
      final Future<Reply> announced = c.announce(<String, Object?>{'text': 'hi'});
      await until(() => (x.state as ExchangeOpen).asking != null);
      x.answer(yes: true);
      expect((await announced).status, 204);
      await x.ended;
      expect(((x.state as ExchangeFinished).result as ExchangeReceived).text, 'hi');
      expect(platform.hotspotStops, 1);
    });

    test('„Hotspot öffnen": WLAN-Sitzung zu, neue über den Hotspot', () async {
      platform
        ..facts = wifi
        ..nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p')
        ..hotspotFacts = withHotspot('127.0.0.1', wifi);
      final BrowserExchange x = exchange(const SendMode(files: <OfferedFile>[], text: 'hi'));
      await x.start();
      final Uri before = (x.state as ExchangeOpen).url;
      await x.useHotspot();
      final ExchangeOpen open = x.state as ExchangeOpen;
      expect(open.way, NetWay.hotspot);
      expect(open.url, isNot(before));
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, before.port),
        throwsA(isA<SocketException>()),
      );
      // Die neue Sitzung läuft: Text abholen, fertig melden.
      final BrowserClient c = BrowserClient(open.url);
      expect((await c.info())['text'], 'hi');
      expect((await c.done()).status, 204);
      await x.ended;
      expect((x.state as ExchangeFinished).result, isA<ExchangeDelivered>());
      expect(platform.hotspotStops, 1);
    });

    test('WLAN fällt weg: Sitzung zu, Meldung; danach Hotspot möglich', () async {
      platform.facts = wifi;
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      final Uri url = (x.state as ExchangeOpen).url;
      platform.changeNetwork(mobile);
      await until(() => x.state is ExchangeFailed);
      expect((x.state as ExchangeFailed).reason, ExchangeFailure.wifiLost);
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, url.port),
        throwsA(isA<SocketException>()),
      );
      platform
        ..nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p')
        ..hotspotFacts = withHotspot('127.0.0.1');
      await x.useHotspot();
      expect((x.state as ExchangeOpen).way, NetWay.hotspot);
      await x.stop();
      await x.ended;
      expect(platform.hotspotStops, 1);
    });

    test('Link kopieren: sensibel in die Zwischenablage, beim Ende geleert; Link teilen', () async {
      platform.facts = wifi;
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      final Uri url = (x.state as ExchangeOpen).url;
      await x.copyLink();
      expect(platform.clipboardText, url.toString());
      await x.shareLink();
      expect(platform.sharedText, url.toString());
      expect(platform.clipboardClears, isEmpty);
      await x.stop();
      expect(platform.clipboardClears, <Duration>[Duration.zero]);
    });

    test('Ohne Kopieren: Zwischenablage bleibt unberührt', () async {
      platform.facts = wifi;
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      await x.stop();
      expect(platform.clipboardClears, isEmpty);
    });

    test('Datei über der Grenze für Browser: vor dem Start abgelehnt, kein Server', () async {
      platform.facts = wifi;
      final File big = File('${dir.path}/big')..writeAsBytesSync(List<int>.filled(11, 0));
      final BrowserExchange x = exchange(
        SendMode(
          files: <OfferedFile>[OfferedFile(path: big.path, name: 'big', size: 11)],
          text: null,
        ),
        settings: AppSettings.defaults(DevicePlatform.android).copyWith(browserSendMaxBytes: 10),
      );
      await x.start();
      expect((x.state as ExchangeFailed).reason, ExchangeFailure.tooLarge);
    });

    test('Speichern scheitert: Fehler sichtbar, Hotspot trotzdem aus', () async {
      platform
        ..nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p')
        ..hotspotFacts = withHotspot('127.0.0.1')
        ..failSaves = 1;
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      final BrowserClient c = BrowserClient((x.state as ExchangeOpen).url);
      final Future<Reply> announced = c.announce(<String, Object?>{
        'files': <Object?>[
          <String, Object?>{'name': 'a.bin', 'size': 1},
        ],
      });
      await until(() => (x.state as ExchangeOpen).asking != null);
      x.answer(yes: true);
      expect((await announced).status, 204);
      expect((await c.put(0, 0, <int>[7], last: true)).status, 204);
      await x.ended;
      expect((x.state as ExchangeFailed).reason, ExchangeFailure.saveFailed);
      expect(platform.hotspotStops, 1);
    });

    test('Bildschirm zu während des Starts: kein Server bleibt offen', () async {
      platform
        ..nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p')
        ..hotspotFacts = withHotspot('127.0.0.1');
      final BrowserExchange x = exchange(const ReceiveMode());
      final Future<void> starting = x.start();
      await x.stop();
      await starting;
      await x.ended;
      expect(x.state, isNot(isA<ExchangeOpen>()));
      expect(platform.hotspotStops, 1);
    });

    test('Hotspot scheitert: Grund sichtbar, kein Server', () async {
      platform.nextHotspot = const HotspotDown(HotspotError.incompatibleMode);
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      expect((x.state as ExchangeFailed).reason, ExchangeFailure.incompatibleMode);
    });

    test('Hotspot ohne Adresse: Fehler, Hotspot wieder aus', () async {
      platform.nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p');
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      final ExchangeFailed failed = x.state as ExchangeFailed;
      expect(failed.reason, ExchangeFailure.noAddress);
      // Befund des Geräts sichtbar, damit der Nutzer ihn melden kann.
      expect(failed.detail, platform.diagnosis);
      expect(platform.hotspotStops, 1);
    });

    test('Hotspot verschwindet: Sitzung zu; erneut versuchen öffnet wieder den Hotspot', () async {
      platform.nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p');
      platform.hotspotFacts = withHotspot('127.0.0.1');
      final BrowserExchange x = exchange(const ReceiveMode());
      await x.start();
      expect(x.state, isA<ExchangeOpen>());
      platform.changeNetwork(mobile);
      await until(() => x.state is ExchangeFailed && platform.hotspotStops > 0);
      expect((x.state as ExchangeFailed).reason, ExchangeFailure.hotspotLost);
      platform.hotspotFacts = withHotspot('127.0.0.1');
      await x.retry();
      expect((x.state as ExchangeOpen).way, NetWay.hotspot);
      await x.stop();
      await x.ended;
      expect(platform.hotspotStops, 2);
    });

    test('Bildschirm zu: Server und Hotspot aus', () async {
      platform.nextHotspot = const HotspotUp(ssid: 's', passphrase: 'p');
      platform.hotspotFacts = withHotspot('127.0.0.1');
      final BrowserExchange x = exchange(const SendMode(files: <OfferedFile>[], text: 'hi'));
      await x.start();
      final Uri url = (x.state as ExchangeOpen).url;
      await x.stop();
      await x.ended;
      expect(platform.hotspotStops, 1);
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, url.port),
        throwsA(isA<SocketException>()),
      );
    });
  });
}
