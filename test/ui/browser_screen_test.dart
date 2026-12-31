// WHAT: Bildschirm „Mit Person in der Nähe teilen" (D42): WLAN mit einem QR-Code, Hotspot als zweiter Weg mit zwei QR-Codes, Fehler mit Ausweg, Schließen = alles zu.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/browser_exchange.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/browser/browser_server.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/ui/browser_screen.dart';
import 'package:simpleshare/ui/qr_view.dart';

import '../support/fake_port.dart';
import '../support/world.dart';

void main() {
  late Directory dir;
  late FakePlatform platform;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('screen');
    platform = FakePlatform(dir)
      ..facts = const NetworkFacts(interfaces: <LocalInterface>[], metered: true);
  });
  tearDown(() async => dir.delete(recursive: true));

  Future<BrowserExchange> show(WidgetTester tester) async {
    final BrowserExchange exchange = BrowserExchange(
      platform: platform,
      policy: testPolicy,
      page: const BrowserPage(html: 'h', script: 's', wire: 'w', cipher: 'a', style: 'c'),
      settings: AppSettings.defaults(DevicePlatform.android),
      mode: const ReceiveMode(),
      addressWait: const Duration(milliseconds: 200),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BrowserScreen(
          controller: AppController(platform: platform),
          exchange: exchange,
        ),
      ),
    );
    return exchange;
  }

  /// WHY im Wechsel: der Server braucht echte Zeit, die Wartezeiten des Ablaufs die Test-Uhr.
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (int i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue);
    await tester.pump();
  }

  testWidgets('WLAN und Hotspot nicht zugleich: Grund + WLAN-Einstellungen', (
    WidgetTester t,
  ) async {
    platform.nextHotspot = const HotspotDown(HotspotError.incompatibleMode);
    final BrowserExchange exchange = await show(t);
    await settle(t, () => exchange.state is ExchangeFailed);
    expect(find.textContaining('cannot run Wi-Fi and hotspot at once'), findsOneWidget);
    await t.tap(find.text('Wi-Fi settings'));
    await t.pump();
    expect(platform.wifiSettingsOpened, 1);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('Offen: zwei QR-Codes mit WLAN und Seite; Schließen beendet Hotspot', (
    WidgetTester t,
  ) async {
    platform
      ..nextHotspot = const HotspotUp(ssid: 'DIRECT-x', passphrase: 'pw12345678')
      ..hotspotFacts = const NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '127.0.0.1', transport: Transport.hotspot, prefixLength: 24),
        ],
        metered: true,
      );
    final BrowserExchange exchange = await show(t);
    await settle(t, () => exchange.state is ExchangeOpen);
    final List<QrView> codes = t.widgetList<QrView>(find.byType(QrView)).toList();
    expect(codes, hasLength(2));
    expect(codes.first.data, 'WIFI:T:WPA;S:DIRECT-x;P:pw12345678;;');
    expect(codes.last.data, startsWith('http://127.0.0.1:'));
    expect(Uri.parse(codes.last.data).fragment, hasLength(43));
    await t.pumpWidget(const SizedBox());
    await settle(t, () => platform.hotspotStops == 1);
  });

  testWidgets('WLAN: ein QR-Code mit Link, Link kopieren; Hotspot als zweiter Weg', (
    WidgetTester t,
  ) async {
    platform
      ..facts = const NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '127.0.0.1', transport: Transport.wifi, prefixLength: 8),
        ],
        metered: false,
      )
      ..nextHotspot = const HotspotUp(ssid: 'DIRECT-y', passphrase: 'pw87654321')
      ..hotspotFacts = const NetworkFacts(
        interfaces: <LocalInterface>[
          LocalInterface(ip: '127.0.0.1', transport: Transport.wifi, prefixLength: 8),
          LocalInterface(ip: '127.0.0.2', transport: Transport.hotspot, prefixLength: 24),
        ],
        metered: false,
      );
    final BrowserExchange exchange = await show(t);
    await settle(t, () => exchange.state is ExchangeOpen);
    final QrView link = t.widget<QrView>(find.byType(QrView));
    expect(link.data, startsWith('http://127.0.0.1:'));
    expect(find.text('Scan with the camera.  Both on the same Wi-Fi.'), findsOneWidget);
    await t.tap(find.text('Copy link'));
    await settle(t, () => platform.clipboardText != null);
    expect(platform.clipboardText, link.data);
    await t.tap(find.text('Not on the same Wi-Fi? Open hotspot'));
    await settle(
      t,
      () => exchange.state is ExchangeOpen && (exchange.state as ExchangeOpen).hotspot != null,
    );
    final List<QrView> codes = t.widgetList<QrView>(find.byType(QrView)).toList();
    expect(codes, hasLength(2));
    expect(codes.first.data, 'WIFI:T:WPA;S:DIRECT-y;P:pw87654321;;');
    expect(codes.last.data, startsWith('http://127.0.0.2:'));
    await t.pumpWidget(const SizedBox());
    await settle(t, () => platform.hotspotStops == 1 && platform.clipboardClears.isNotEmpty);
  });
}
