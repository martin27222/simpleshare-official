// WHAT: „Link für andere" in der App: Empfängerliste → Link, Rückfrage bei großen Inhalten, Einrichtung, Pflege (PLAN_PUBLIC_LINKS L2, L7, L8, L13, L16).
// Gegen den WebDAV-Nachbau.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/ui/link_settings.dart';
import 'package:simpleshare/ui/links_screen.dart';
import 'package:simpleshare/ui/undo.dart';
import 'package:simpleshare/ui/qr_view.dart';

import '../support/fake_port.dart';
import '../support/fake_webdav.dart';
import '../support/harness.dart';
import '../support/world.dart';
import '../support/real_until.dart';

const String _base = 'https://teilen.example.org/';
const String _dir = 'publicsharing';

class _Phone {
  _Phone(this.controller, this.platform) {
    controller.messages.listen(messages.add);
  }

  final AppController controller;
  final FakePlatform platform;
  final List<UiMessage> messages = <UiMessage>[];

  Future<void> configure() =>
      controller.updateSettings(controller.node.settings.copyWith(linkPublicBase: () => _base));

  /// Teilt eine Datei über den Teilen-Dialog und wählt „Link für andere".
  Future<void> shareFileAsLink(String name, List<int> bytes) async {
    final File file = await File(p.join((await tempDir()).path, name)).writeAsBytes(bytes);
    await controller.send(
      SharedFiles(<IncomingFile>[IncomingFile(path: file.path, name: name, mime: null)]),
      viaSystem: false,
    );
    await controller.shareAsLink(zip: false);
    await pumpEventQueue(); // Rückmeldungen kommen über einen Stream.
  }
}

void main() {
  // WHY: die Entschlüsselungsseite kommt über `rootBundle` aus den Assets.
  TestWidgetsFlutterBinding.ensureInitialized();
  late TestWorld world;
  late FakeWebDav dav;
  late _Phone phone;
  // Ersetzt einzelne Dateien der öffentlichen Website (Anbieter verändert Dateien).
  Uint8List? Function(String path)? tamper;

  setUp(() async {
    // WHY: die Bindung lässt sonst jede HTTP-Anfrage mit 400 scheitern (README.md § Pitfalls).
    HttpOverrides.global = null;
    world = await TestWorld.start();
    dav = world.fake;
    dav.plant('/$_dir/.keep', <int>[]);
    tamper = null;
    final Member member = await world.addMember('Handy', platform: DevicePlatform.android);
    final FakePlatform platform = FakePlatform(member.store.root);
    await member.identity.save(platform.secrets);
    final AppController controller = AppController(
      platform: platform,
      clock: world.clock,
      policy: testPolicy,
      directPort: 0,
      chunkBytes: testChunkBytes,
      kdf: fastKdf(),
      linkHttp: () => MockClient((http.Request request) async {
        final String path = request.url.path.replaceFirst(RegExp(r'/$'), '/index.html');
        final Uint8List? bytes = tamper?.call(path) ?? dav.file('/$_dir$path');
        return bytes == null ? http.Response('', 404) : http.Response.bytes(bytes, 200);
      }),
    );
    phone = _Phone(controller, platform);
    await controller.start();
    addTearDown(controller.shutdown);
  });

  test('Upload-Ordner: nur einfache Namen, nie im oder über dem Ordner der Gruppe (L6)', () {
    expect(checkLinkUploadDir('/teilen/neu/'), 'teilen/neu');
    expect(checkLinkUploadDir('SimpleShare-public'), 'SimpleShare-public');
    for (final String bad in <String>[
      '',
      '../x',
      'a/./b',
      'a b',
      'SimpleShare',
      'simpleshare/V1',
      'SimpleShare/v1/links',
    ]) {
      expect(() => checkLinkUploadDir(bad), throwsFormatException, reason: bad);
    }
  });

  test(
    'Datei aus der Empfängerliste wird Link: Zwischenablage, Meine Links, Outbox leer',
    () async {
      await phone.configure();
      await phone.shareFileAsLink('bericht.pdf', List<int>.filled(3000, 7));

      final LinkRecord record = phone.messages.whereType<LinkReady>().single.record;
      expect(phone.platform.clipboardText, record.link);
      expect(record.link, startsWith('${_base}s/${record.linkId}/#'));
      expect(record.name, 'bericht.pdf');
      expect(record.size, 3000);
      expect(record.expiresAt.difference(record.createdAt).inDays, config.linkTtlDefaultDays);
      expect(dav.file('/$_dir/${LinkPaths.head(record.linkId)}'), isNotNull);
      expect(phone.controller.view!.outbox, isEmpty);
      expect(phone.controller.linkJob, isNull);
      expect((await phone.controller.links()).single.linkId, record.linkId);

      await phone.controller.shareLink(record);
      expect(phone.platform.sharedText, record.link);

      await phone.controller.revokeLink(record);
      expect(await phone.controller.links(), isEmpty);
      expect(dav.pathsUnder('/$_dir/s/${record.linkId}'), isEmpty);
    },
  );

  // ux-regel: L3 S1
  // WHY ohne Erfolgsfall: das Test-Konto ist http (FakeWebDav), die Oberfläche verlangt https;
  // Prüfen und Speichern selbst testet „Link für andere einrichten" über den Controller.
  testWidgets('Link-Konto speichert beim Verlassen: ungültig → nichts gespeichert, Meldung; '
      'Knopf „Saved" ohne Änderung', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: <Widget>[
              const TextField(key: Key('outside')),
              LinkSettingsSection(controller: phone.controller),
            ],
          ),
        ),
      ),
    );
    await realUntil(tester, () => find.text('Saved').evaluate().isNotEmpty);
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey<String>('link-save'))).onPressed,
      isNull,
    );
    final Finder base = find.widgetWithText(TextField, 'Public address');

    await tester.enterText(base, 'kaputt');
    await tester.pump();
    expect(find.text('Save'), findsOneWidget);
    await tester.tap(find.byKey(const Key('outside')));
    await tester.pump();
    expect(find.text('Only an https address without ?, # or credentials.'), findsOneWidget);
    expect(phone.controller.node.settings.linkPublicBase, isNull);

    // Zweites Verlassen ohne Änderung: kein neuer Versuch, keine Falle (L3).
    await tester.tap(base);
    await tester.pump();
    await tester.tap(find.byKey(const Key('outside')));
    await tester.pump();
    expect(find.text('Save'), findsOneWidget);
    expect(phone.controller.node.settings.linkPublicBase, isNull);
  });

  testWidgets('Meine Links: QR-Knopf zeigt den Link als QR-Code und als Text', (
    WidgetTester tester,
  ) async {
    final LinkRecord record = (await tester.runAsync(() async {
      await phone.configure();
      await phone.shareFileAsLink('foto.jpg', List<int>.filled(500, 3));
      return phone.messages.whereType<LinkReady>().single.record;
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: UndoScope(
          queue: UndoQueue(),
          child: LinksScreen(controller: phone.controller),
        ),
      ),
    );
    await realUntil(tester, () => find.byTooltip('Show QR code').evaluate().isNotEmpty);

    await tester.tap(find.byTooltip('Show QR code'));
    await tester.pumpAndSettle();
    expect(tester.widget<QrView>(find.byType(QrView)).data, record.link);
    expect(find.text(record.link), findsOneWidget);
    // WHY: die Liste lädt über echtes HTTP; dessen Leerlauf-Timer (15 s) laufen in der Test-Uhr.
    await tester.pump(const Duration(seconds: 16));
  });

  test('Nicht eingerichtet: Hinweis, Geteiltes wird verworfen', () async {
    await phone.shareFileAsLink('a.bin', <int>[1, 2, 3]);

    expect(phone.messages.whereType<LinkNotSetUp>(), hasLength(1));
    expect(phone.controller.view!.outbox, isEmpty);
    expect(dav.pathsUnder('/$_dir/s'), isEmpty);
  });

  test('Über der Warngrenze: Rückfrage; „Abbrechen" lädt nichts hoch (L13)', () async {
    await phone.configure();
    await phone.controller.updateSettings(
      phone.controller.node.settings.copyWith(linkWarnBytes: config.linkWarnBytesChoices.first),
    );
    // WHY Dateiauswahl statt Teilen-Dialog: keine 500-MB-Kopie in die Outbox; Datei ist dünn
    // besetzt (sparse) und kostet so keinen Platz.
    final File big = File(p.join((await tempDir()).path, 'gross.bin'));
    final RandomAccessFile raf = await big.open(mode: FileMode.write);
    await raf.truncate(config.linkWarnBytesChoices.first + 1);
    await raf.close();
    phone.platform.nextPickedFiles = <IncomingFile>[
      IncomingFile(path: big.path, name: 'gross.bin', mime: null),
    ];
    final Future<void> running = phone.controller.linkFromPicker();
    await until(() => phone.messages.whereType<ConfirmLargeLink>().isNotEmpty);
    expect(phone.messages.whereType<ConfirmLargeLink>().single.size, greaterThan(500000000));
    phone.controller.confirmLargeLink(go: false);
    await running;

    expect(phone.messages.whereType<LinkReady>(), isEmpty);
    expect(dav.pathsUnder('/$_dir/s'), isEmpty);
    expect(phone.controller.linkJob, isNull);
    expect(big.existsSync(), isFalse, reason: 'Zwischenkopie der Auswahl wird gelöscht');
  });

  test('Text aus der Empfängerliste wird Text-Link', () async {
    await phone.configure();
    await phone.controller.updateSettings(
      phone.controller.node.settings.copyWith(textAsksRecipient: true),
    );
    await phone.controller.send(const SharedText('geheim'), viaSystem: false);
    await phone.controller.shareAsLink(zip: false);

    final LinkRecord record = phone.messages.whereType<LinkReady>().single.record;
    expect(record.kind, LinkKind.text);
    expect(record.size, utf8.encode('geheim').length);
  });

  test('Einrichtung prüfen: richtig → ok; Anbieter verändert Dateien → altered (L2)', () async {
    final AppSettings candidate = phone.controller.node.settings.copyWith(
      linkPublicBase: () => _base,
    );
    expect(
      await phone.controller.probeLinkSettings(candidate, await phone.controller.linkAccount()),
      LinkProbe.ok,
    );

    tamper = (String path) => path.contains('probe-') ? utf8.encode('anders') : null;
    expect(
      await phone.controller.probeLinkSettings(candidate, await phone.controller.linkAccount()),
      LinkProbe.altered,
    );
  });

  test('Tägliche Pflege: veränderte Seite → Link widerrufen + Hinweis (L16)', () async {
    await phone.configure();
    await phone.shareFileAsLink('a.bin', <int>[1, 2, 3]);
    final LinkRecord record = phone.messages.whereType<LinkReady>().single.record;
    await phone.controller.setAppOpen(true);

    tamper = (String path) => path == '/${LinkPaths.page(record.linkId)}'
        ? utf8.encode('<script>stehlen()</script>')
        : null;
    world.advance(const Duration(days: 2));
    await phone.controller.syncNow();

    expect(await phone.controller.links(), isEmpty);
    final LinkTampered notice = phone.messages
        .whereType<NoticeMessage>()
        .map((NoticeMessage m) => m.notice)
        .whereType<LinkTampered>()
        .single;
    expect(notice.count, 1);
    expect(noticeAction(notice), NoticeAction.open);
  });
}

/// Wartet, bis [done] stimmt (nebenläufige Abläufe).
Future<void> until(bool Function() done) async {
  final DateTime end = DateTime.now().add(const Duration(seconds: 20));
  while (!done()) {
    if (DateTime.now().isAfter(end)) {
      fail('Bedingung nach 20 s nicht erfüllt');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
