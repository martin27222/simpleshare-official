// WHAT: Oberfläche im Ganzen: richtiger Bildschirm je Stand, beide Sprachen, Empfängerliste nach dem Teilen einer Datei (PLAN D6, D35).  Die Abläufe selbst prüft `controller_test.dart`.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/group/group_setup.dart' as setup;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/ui/app.dart';
import 'package:simpleshare/ui/common.dart';

import '../support/fake_port.dart';
import '../support/harness.dart';
import '../support/real_until.dart';
import '../support/world.dart';

void main() {
  Future<AppController> launch(WidgetTester tester, FakePlatform platform, TestWorld? world) async {
    final AppController controller = AppController(
      platform: platform,
      clock: world?.clock ?? () => DateTime.now().toUtc(),
      policy: testPolicy,
      directPort: 0,
      chunkBytes: testChunkBytes,
    );
    await tester.runAsync(controller.start);
    addTearDown(() => tester.runAsync(controller.shutdown));
    await tester.pumpWidget(SimpleShareApp(controller: controller, fastCrypto: false));
    await tester.pump();
    return controller;
  }

  void useLanguage(WidgetTester tester, String code) {
    tester.binding.platformDispatcher.localesTestValue = <Locale>[Locale(code)];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
  }

  testWidgets('Nicht eingerichtet: Einrichtung auf Deutsch, leere Felder werden abgelehnt', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    final Directory dir = (await tester.runAsync(tempDir))!;
    await launch(tester, FakePlatform(dir), null);

    expect(find.text('Einrichten'), findsOneWidget);
    expect(find.text('WebDAV-Adresse'), findsNothing, reason: 'erst die Wahl, dann Fachbegriffe');
    await tester.tap(find.text('Zwischen eigenen Geräten'));
    await tester.pump();
    expect(find.widgetWithText(TextFormField, 'Testgerät'), findsOneWidget);
    await tester.tap(find.text('Neue Gruppe anlegen'));
    await tester.pump();
    expect(find.text('Pflichtfeld'), findsNWidgets(2));
  });

  // ux-regel: K4 L4
  testWidgets('Einrichtung: Cmd/Ctrl+Enter = Hauptknopf, Esc = Abbrechen; Abbrechen neben dem '
      'Hauptknopf', (WidgetTester tester) async {
    useLanguage(tester, 'de');
    final Directory dir = (await tester.runAsync(tempDir))!;
    await launch(tester, FakePlatform(dir), null);
    await tester.tap(find.text('Zwischen eigenen Geräten'));
    await tester.pump();

    await tester.enterText(find.widgetWithText(TextFormField, 'Benutzer'), 'max@example.org');
    await tester.enterText(find.widgetWithText(TextFormField, 'App-Passwort'), 'geheim');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text('Code prüfen'), findsOneWidget);
    final Offset main = tester.getCenter(find.text('Code prüfen'));
    final Offset cancel = tester.getCenter(find.text('Zurück'));
    expect((main.dy - cancel.dy).abs(), lessThan(1), reason: 'nebeneinander');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Code prüfen'), findsNothing);
    expect(find.text('Bestehender Gruppe beitreten'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Zwischen eigenen Geräten'), findsOneWidget, reason: 'Esc: zurück zur Wahl');
  });

  // ux-regel: E2
  testWidgets('Start gescheitert: Meldung mit Nummer, „Neu laden" startet erneut', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    ErrorLog.resetForTest();
    final Directory dir = (await tester.runAsync(tempDir))!;
    final _FailingOnce platform = _FailingOnce(dir);
    final AppController controller = await launch(tester, platform, null);

    final String code = controller.failureCode!;
    expect(ErrorLog.entries.single.code, code);
    expect(find.textContaining('(Fehler $code)'), findsOneWidget);
    await tester.tap(find.text('Fehlerprotokoll kopieren'));
    // ux-regel: E4 – Kopieren nennt zuerst App-Version und Gerätetyp.
    await realUntil(tester, () => platform.clipboardText?.contains(code) ?? false);
    expect(platform.clipboardText, startsWith('SimpleShare - · android\n\n'));

    await tester.tap(find.text('Neu laden'));
    await realUntil(tester, () => find.text('Einrichten').evaluate().isNotEmpty);
    expect(controller.phase, AppPhase.setup);
  });

  // ux-regel: R1 N3
  testWidgets('Fensterbreiten schmal, mittel, breit ohne Überlauf (Start, Verlauf, Einstellungen); '
      'Verlauf zu bleibt nach Neustart zu', (WidgetTester tester) async {
    useLanguage(tester, 'de');
    late TestWorld world;
    late FakePlatform platform;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      await world.addMember('Mac mit einem sehr langen Gerätenamen, der umbrechen muss');
      platform = FakePlatform(phone.store.root);
      await phone.identity.save(platform.secrets);
    });
    AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.text('Verlauf').evaluate().isNotEmpty);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final double width in <double>[320, 700, 1400]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Start bei $width');
      await tester.tap(find.byTooltip('Einstellungen'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull, reason: 'Einstellungen bei $width');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(seconds: 1));
    }

    expect(controller.node.settings.showHistory, isTrue);
    await tester.tap(find.text('Verlauf'));
    await realUntil(tester, () => !controller.node.settings.showHistory);
    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);

    controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.text('Verlauf').evaluate().isNotEmpty);
    expect(controller.node.settings.showHistory, isFalse);
  });

  testWidgets('Andere Sprache als Deutsch: Englisch', (WidgetTester tester) async {
    useLanguage(tester, 'fr');
    final Directory dir = (await tester.runAsync(tempDir))!;
    await launch(tester, FakePlatform(dir), null);

    expect(find.text('Only with friends nearby'), findsOneWidget);
  });

  testWidgets('Ohne Konto: Wahl zuerst, danach nur der Gerätename (F_freunde E2)', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    final Directory dir = (await tester.runAsync(tempDir))!;
    await launch(tester, FakePlatform(dir), null);

    await tester.tap(find.text('Nur mit Freunden in der Nähe'));
    await tester.pump();
    expect(find.text('WebDAV-Adresse'), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Testgerät'), findsOneWidget);
    expect(find.text('Los geht’s'), findsOneWidget);
    await tester.tap(find.text('Zurück'));
    await tester.pump();
    expect(find.text('Zwischen eigenen Geräten'), findsOneWidget);
  });

  testWidgets('Ohne Konto: Startbildschirm und Einstellungen ohne Links und Server (E3)', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    late FakePlatform platform;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      final LocalStore store = await tempStore();
      platform = FakePlatform(store.root);
      await setup.createLocalGroup(
        deviceName: 'Mac',
        platform: DevicePlatform.macos,
        store: store,
        secrets: platform.secrets,
        clock: () => DateTime.now().toUtc(),
      );
    });
    final AppController controller = await launch(tester, platform, null);
    await realUntil(tester, () => find.text('Datei senden').evaluate().isNotEmpty);
    expect(controller.hasServer, isFalse);
    expect(find.byTooltip('Meine Links'), findsNothing);
    expect(find.text('Jetzt abrufen'), findsNothing);
    expect(find.text('Zwischenablage senden'), findsNothing);
    await tester.tap(find.byTooltip('Einstellungen'));
    await tester.pumpAndSettle();
    expect(find.text('Server umziehen'), findsNothing);
  });

  testWidgets('Mehrere Dateien: Häkchen „Als ZIP senden" unten, Tipp sendet ein ZIP (D43)', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    late TestWorld world;
    late FakePlatform platform;
    late List<IncomingFile> files;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      await world.addMember('Mac');
      platform = FakePlatform(phone.store.root);
      await phone.identity.save(platform.secrets);
      final Directory dir = await tempDir();
      files = <IncomingFile>[
        for (final String name in <String>['a.jpg', 'b.jpg'])
          IncomingFile(
            path: (await File(p.join(dir.path, name)).writeAsBytes(<int>[1, 2])).path,
            name: name,
            mime: 'image/jpeg',
          ),
      ];
    });
    final AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.text('Datei senden').evaluate().isNotEmpty);

    platform.emit(ShareIntent(SharedFiles(files), shortcutDeviceId: null));
    await realUntil(tester, () => find.text('Senden an').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2 Dateien in einer ZIP-Datei'), findsOneWidget);
    // Häkchen steht unter allen Zielen.
    expect(
      tester.getTopLeft(find.text('Als ZIP senden')).dy,
      greaterThan(tester.getTopLeft(find.text('Mac')).dy),
    );
    await tester.tap(find.text('Als ZIP senden'));
    await tester.pump();
    final Object? syncBefore = controller.node.lastSync?.report;
    await tester.tap(find.text('Mac'));
    await realUntil(tester, () => platform.left == 1);
    final OutboxEntry entry = (await tester.runAsync(controller.store.outbox))!.single;
    expect(entry.meta.name, endsWith('.zip'));
    // WHY warten: der angestoßene Sync-Lauf muss enden, bevor der Test den Knoten beendet.
    await realUntil(tester, () => !identical(controller.node.lastSync?.report, syncBefore));

    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);
  });

  testWidgets('Eingerichtet: Startbildschirm; geteilte Datei öffnet die Empfängerliste, '
      'Tipp sendet', (WidgetTester tester) async {
    useLanguage(tester, 'de');
    late TestWorld world;
    late FakePlatform platform;
    late IncomingFile file;
    late String macId;
    await tester.runAsync(() async {
      // WHY: die Test-Umgebung für Widgets ersetzt sonst jeden HTTP-Zugriff durch „400".
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      macId = (await world.addMember('Mac')).identity.deviceId;
      // WHY neu laden: das Handy kennt den Mac erst nach dessen Aufnahme.
      platform = FakePlatform(phone.store.root);
      await phone.identity.save(platform.secrets);
      final File f = File(p.join((await tempDir()).path, 'bild.jpg'));
      await f.writeAsBytes(<int>[1, 2, 3]);
      file = IncomingFile(path: f.path, name: 'bild.jpg', mime: 'image/jpeg');
    });
    final AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.text('Datei senden').evaluate().isNotEmpty);
    expect(find.text('Zwischenablage senden'), findsOneWidget);

    platform.emit(ShareIntent(SharedFiles(<IncomingFile>[file]), shortcutDeviceId: null));
    await realUntil(tester, () => find.text('Senden an').evaluate().isNotEmpty);
    // Das Blatt fährt noch herein.
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Mac'), findsOneWidget);
    // „Alle" nur bei mehr als einem anderen Gerät; „Als ZIP senden" nur bei mehreren Dateien.
    expect(find.text('Alle'), findsNothing);
    expect(find.text('Als ZIP senden'), findsNothing);
    // „Link für andere" steht immer da; ohne Einrichtung gesperrt mit Hinweis.
    final ListTile linkTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Link (WebDAV)'),
    );
    expect(linkTile.enabled, isFalse);
    expect(
      find.text('Link für andere ist noch nicht eingerichtet (Einstellungen).'),
      findsOneWidget,
    );
    // Freunde und „Person in der Nähe" hinter einem Eintrag; ohne Freund nur der Hinweis.
    expect(find.text('Person in der Nähe'), findsNothing);
    await tester.tap(find.text('Freunde / In der Nähe'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Noch keine Freunde – hinzufügen unter „Geräte“.'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Noch keine Freunde – hinzufügen unter „Geräte“.'), findsNothing);

    final Object? syncBefore = controller.node.lastSync?.report;
    await tester.tap(find.text('Mac'));
    await realUntil(tester, () => platform.left == 1);
    expect(controller.pendingSend, isNull);
    final OutboxEntry entry = (await tester.runAsync(controller.store.outbox))!.single;
    expect((entry.meta.target! as SendToDevices).deviceIds, <String>[macId]);

    // WHY warten: der angestoßene Sync-Lauf muss enden, bevor der Test den Knoten beendet.
    await realUntil(tester, () => !identical(controller.node.lastSync?.report, syncBefore));
    // Status steht in der Liste unter den Knöpfen, ohne Weg (Details standardmäßig aus, UX S4).
    await realUntil(
      tester,
      () => find.text('an Mac · Auf dem Server · wartet auf Mac').evaluate().isNotEmpty,
    );

    // Tipp auf „Verlauf" klappt zu und wieder auf – dieselbe Einstellung wie in den Einstellungen.
    expect(controller.node.settings.showHistory, isTrue);
    // WHY auf das Symbol warten: die Einstellung wird erst gespeichert, dann neu gezeichnet.
    await tester.tap(find.text('Verlauf'));
    await realUntil(tester, () => find.byIcon(Icons.expand_more).evaluate().isNotEmpty);
    expect(controller.node.settings.showHistory, isFalse);
    await tester.tap(find.text('Verlauf'));
    await realUntil(tester, () => find.byIcon(Icons.expand_less).evaluate().isNotEmpty);
    expect(controller.node.settings.showHistory, isTrue);

    // WHY nicht in `runAsync`: die Gerätesuche läuft mit Fristen der Test-Uhr; die rückt nur `pump` vor.
    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);
  });

  testWidgets('Meine Links ohne Einrichtung: Hinweis, Knöpfe gesperrt; Einstellungen zeigen '
      'den Abschnitt', (WidgetTester tester) async {
    useLanguage(tester, 'de');
    late FakePlatform platform;
    late TestWorld world;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      platform = FakePlatform(phone.store.root);
      await phone.identity.save(platform.secrets);
    });
    final AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.byTooltip('Meine Links').evaluate().isNotEmpty);

    await tester.tap(find.byTooltip('Meine Links'));
    await realUntil(tester, () => find.text('Keine gültigen Links.').evaluate().isNotEmpty);
    expect(
      find.text('Link für andere ist noch nicht eingerichtet (Einstellungen).'),
      findsOneWidget,
    );
    final FilledButton files = tester.widget<FilledButton>(
      find.ancestor(of: find.text('Dateien als Link'), matching: find.byType(FilledButton)),
    );
    expect(files.onPressed, isNull);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Einstellungen'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('link-save')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Gespeichert'), findsOneWidget);
    expect(find.text('Öffentliche Adresse'), findsOneWidget);
    expect(find.text('Ausschalten'), findsNothing);

    // WHY warten: das Konto wird echt gelesen; erst danach zählt Getipptes als Änderung.
    await realUntil(
      tester,
      () => find
          .byType(TextField)
          .evaluate()
          .any((Element e) => (e.widget as TextField).controller?.text.startsWith('http') ?? false),
    );
    // Falsche Adresse wird vor jeder Anfrage abgelehnt.
    await tester.enterText(find.widgetWithText(TextField, 'Öffentliche Adresse'), 'http://x.org');
    // WHY: am oberen Rand liegt der Knopf sonst unter der Titelleiste.
    await tester.pump(); // WHY: der Knopf zeigt „Speichern“ erst nach dem nächsten Bild.
    await tester.ensureVisible(find.text('Speichern'));
    await tester.pump();
    await tester.tap(find.text('Speichern'));
    await tester.pump();
    expect(find.text('Nur https-Adresse ohne ?, # und Zugangsdaten.'), findsOneWidget);
    expect(controller.node.settings.linkPublicBase, isNull);

    // ux-regel: S3 – die Wahl „Dunkel" macht die laufende App dunkel.
    BuildContext page() => tester.element(find.text('Öffentliche Adresse'));
    expect(Theme.of(page()).brightness, Brightness.light);
    unawaited(
      controller.updateSettings(controller.node.settings.copyWith(theme: ThemeChoice.dark)),
    );
    // WHY auf die Helligkeit warten: gespeichert wird echt (Datei), erst danach baut die App neu.
    await realUntil(tester, () => Theme.of(page()).brightness == Brightness.dark);

    // ux-regel: S2 – „Open-Source-Lizenzen" ist der letzte Eintrag und öffnet die Lizenzseite.
    final Finder licenses = find.widgetWithText(ListTile, 'Open-Source-Lizenzen');
    // WHY eigene Liste angeben: Textfelder bringen eigene Scrollables mit.
    final Finder list = find
        .ancestor(of: find.text('Öffentliche Adresse'), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(licenses, 200, scrollable: list);
    await tester.pump(const Duration(seconds: 1));
    final double licensesBottom = tester.getRect(licenses).bottom;
    for (final Element tile in find.byType(ListTile).evaluate()) {
      expect(tester.getRect(find.byWidget(tile.widget)).bottom, lessThanOrEqualTo(licensesBottom));
    }
    await tester.tap(licenses);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LicensePage), findsOneWidget);

    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);
  });

  testWidgets('Vertraute WLANs: Stufe wählen öffnet die Liste; aktuelles WLAN mit einem Tipp, '
      'entfernen mit Rückgängig, Name von Hand, fehlendes Recht mit „Erlauben" (D27)', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    NetworkFacts wifi(WifiName name) => NetworkFacts(
      interfaces: <LocalInterface>[
        LocalInterface(ip: '127.0.0.1', transport: Transport.wifi, wifi: name),
      ],
      metered: false,
    );
    const KnownWifi home = KnownWifi('Zuhause', WifiSecurity.personal);
    late FakePlatform platform;
    late TestWorld world;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      platform = FakePlatform(phone.store.root)..facts = wifi(home);
      await phone.identity.save(platform.secrets);
    });
    final AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.byTooltip('Einstellungen').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Einstellungen'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(const ValueKey<String>('wifi-background')));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('In vertrauten WLANs').last);
    await realUntil(
      tester,
      () => find.text('Aktuelles WLAN „Zuhause“ vertrauen').evaluate().isNotEmpty,
    );
    expect(controller.node.settings.backgroundWifi, WifiBackground.trusted);
    // WHY: erst nach dem Übergang nimmt der neue Bildschirm Tipps an.
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.byKey(const ValueKey<String>('wifi-trust-current')));
    await realUntil(tester, () => find.text('„Zuhause“ ist vertraut.').evaluate().isNotEmpty);
    expect(controller.node.settings.trustedWifis.single.security, WifiSecurity.personal);
    // Der Port bleibt bei geschlossener App in diesem WLAN offen.
    await tester.runAsync(() => controller.node.setAppOpen(false));
    expect(platform.background.last.readsWifiName, isTrue);
    await tester.runAsync(() => controller.node.setAppOpen(true));

    // Entfernen (UX D1): sofort ausgeblendet, gespeichert erst nach Ablauf der Frist.
    await tester.tap(find.byTooltip('Entfernen'));
    await tester.pump();
    expect(find.text('Rückgängig'), findsOneWidget);
    expect(find.byTooltip('Entfernen'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Rückgängig'));
    await tester.pump(config.undoDelay * 2);
    expect(find.byTooltip('Entfernen'), findsOneWidget);
    expect(controller.node.settings.trustedWifis, hasLength(1));

    await tester.tap(find.byKey(const ValueKey<String>('wifi-add-name')));
    await tester.pump(const Duration(seconds: 1));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('1 bis 32 Zeichen (Umlaute zählen doppelt)'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey<String>('wifi-name-field')), 'Büro');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await realUntil(tester, () => controller.node.settings.trustedWifis.length == 2);
    expect(controller.node.settings.trustedWifis.last.security, isNull);

    platform.changeNetwork(wifi(const UnreadableWifi(WifiUnreadable.permission)));
    await realUntil(tester, () => find.text('Erlauben').evaluate().isNotEmpty);
    await tester.tap(find.byKey(const ValueKey<String>('wifi-allow')));
    await tester.pump();
    // Einmal schon beim Wählen der Stufe, einmal jetzt.
    expect(platform.wifiNameAsked, 2);
    platform.wifiPermission = WifiPermission.blocked;
    await tester.tap(find.byKey(const ValueKey<String>('wifi-allow')));
    await tester.pump();
    expect(platform.permissionSettingsOpened, 1);

    platform.changeNetwork(wifi(const KnownWifi('Café', WifiSecurity.open)));
    await realUntil(
      tester,
      () => find
          .text('„Café“ hat kein Passwort und lässt sich nicht vertrauen.')
          .evaluate()
          .isNotEmpty,
    );

    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);
  });

  testWidgets('Knopf mit drehendem Symbol: gesperrt und drehend, solange der Auftrag läuft', (
    WidgetTester tester,
  ) async {
    final Completer<void> work = Completer<void>();
    int runs = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BusyButton(
            icon: Icons.sync,
            work: () {
              runs++;
              return work.future;
            },
            builder: (BuildContext context, Widget icon, VoidCallback? onPressed) =>
                IconButton(icon: icon, onPressed: onPressed),
          ),
        ),
      ),
    );
    IconButton button() => tester.widget<IconButton>(find.byType(IconButton));
    RotationTransition spin() => tester.widget<RotationTransition>(
      find.descendant(of: find.byType(IconButton), matching: find.byType(RotationTransition)),
    );
    expect(spin().turns.value, 0);
    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(button().onPressed, isNull);
    expect(spin().turns.value, greaterThan(0));
    await tester.tap(find.byType(IconButton));
    expect(runs, 1);
    work.complete();
    await tester.pump();
    await tester.pump();
    expect(button().onPressed, isNotNull);
    expect(spin().turns.value, 0);
  });

  testWidgets('Geräte: drei Wege mit „Prüfen"-Knopf (abschaltbar); Antippen zeigt Details, '
      'falsche Adresse wird erklärt', (WidgetTester tester) async {
    useLanguage(tester, 'de');
    // WHY: schmal wie ein Handy (360 Punkte), dort trat der Fehler auf.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    late FakePlatform platform;
    late TestWorld world;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      await world.addMember('Mac');
      platform = FakePlatform(phone.store.root);
      await phone.identity.save(platform.secrets);
    });
    final AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.byIcon(Icons.devices).evaluate().isNotEmpty);
    await tester.tap(find.byIcon(Icons.devices));
    await realUntil(tester, () => find.text('Mac').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    // Statuszeilen des Macs; „WLAN: …" steht zusätzlich bei den eigenen Adressen.
    Finder status(String way) => find.textContaining(RegExp('^$way: (nicht|erreichbar)'));
    expect(status('WLAN'), findsOneWidget);
    expect(status('Tailnet'), findsOneWidget);
    expect(status('WebDAV'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^WLAN: .* · Tailnet: ', multiLine: true)), findsOneWidget);
    // Handybreite: der Status nutzt mehr als die halbe Zeile, statt zur schmalen Spalte zu werden
    // (Fehler auf dem Gerät).  WHY Breite statt Zeilenzahl: die Testschrift ist breiter als echte.
    expect(tester.getSize(status('WLAN')).width, greaterThan(360 / 2));
    // Oben rechts „Alle prüfen" + je Weg ein Knopf.
    expect(find.byTooltip('Alle Verbindungen prüfen'), findsOneWidget);
    expect(find.byTooltip('Prüfen'), findsNWidgets(3));

    await tester.tap(status('WLAN'));
    await realUntil(tester, () => find.text('WLAN – Mac').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Gemerkte Adressen'), findsOneWidget);
    expect(find.text('Adressen dieses Geräts'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '100.64.0.5');
    await tester.tap(find.byIcon(Icons.search));
    await realUntil(
      tester,
      () => find.textContaining('gehört zum anderen Weg').evaluate().isNotEmpty,
    );
    Navigator.of(tester.element(find.text('WLAN – Mac'))).pop();
    await tester.pump(const Duration(seconds: 1));

    // WHY nicht in `runAsync`: der Abgleich wartet auf Abläufe mit Fristen der Test-Uhr.
    unawaited(
      controller.updateSettings(controller.node.settings.copyWith(showCheckButtons: false)),
    );
    await realUntil(tester, () => find.byTooltip('Prüfen').evaluate().isEmpty);
    expect(find.byTooltip('Alle Verbindungen prüfen'), findsOneWidget);

    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);
  });

  testWidgets('„Immer fragen": bei offener App erscheint die Abfrage; die Wahl speichert', (
    WidgetTester tester,
  ) async {
    useLanguage(tester, 'de');
    late FakePlatform platform;
    late TestWorld world;
    late TestDevice mac;
    late String phoneId;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      world = await TestWorld.start();
      final Member phone = await world.addMember('Handy', platform: DevicePlatform.android);
      phoneId = phone.identity.deviceId;
      mac = await world.addDevice('Mac');
      platform = FakePlatform(phone.store.root);
      await phone.identity.save(platform.secrets);
      await SettingsStore(
        phone.store.root,
        DevicePlatform.android,
      ).save(AppSettings.defaults(DevicePlatform.android).copyWith(filePlace: SavePlace.ask));
    });
    // WHY: im Widget-Test gilt die App sonst nicht als „offen"; Hinweise gingen dann ans System.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final AppController controller = await launch(tester, platform, world);
    await realUntil(tester, () => find.text('Datei senden').evaluate().isNotEmpty);
    await realUntil(tester, () => controller.node.appOpen);
    await tester.runAsync(() async {
      await enqueueFile(
        mac.store,
        data: Stream<List<int>>.value(<int>[7]),
        name: 'bericht.pdf',
        mime: 'application/pdf',
        target: SendToDevices(<String>[phoneId]),
        clock: world.clock,
      );
      await mac.sync();
    });
    await tester.tap(find.text('Jetzt abrufen'));
    await realUntil(tester, () => find.text('Downloads-Ordner').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Galerie'), findsNothing); // PDF: keine Galerie
    expect(find.text('Anderer Ordner …'), findsOneWidget);
    await tester.tap(find.text('Downloads-Ordner'));
    await realUntil(tester, () => platform.saved.isNotEmpty);
    expect(platform.saved.single.target, isA<SaveToDownloads>());

    bool closed = false;
    unawaited(controller.shutdown().then<void>((_) => closed = true));
    await realUntil(tester, () => closed);
  });
}

/// Erster Zugriff auf den Datenordner scheitert (z. B. Speicher nicht bereit), der zweite klappt.
class _FailingOnce extends FakePlatform {
  _FailingOnce(super.dataDir);

  bool _failed = false;

  @override
  Future<Directory> dataDir() async {
    if (!_failed) {
      _failed = true;
      throw const FileSystemException('nicht bereit (Test)');
    }
    return super.dataDir();
  }
}
