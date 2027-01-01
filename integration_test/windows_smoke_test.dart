// WHAT: Prüflauf der C++-Seite (`windows/runner/`) in der echten Windows-App (CI: `.github/workflows/windows.yml`).
// WHY: Unit-Tests sehen nur den Nachbau der Plattform; dieser Lauf ruft jede Methode des Kanals auf, die ohne Nutzer-Dialog auskommt.
// Nicht prüfbar hier: Drop, Leiste, Sprechblasen sichtbar, Dateidialoge, WLAN (Runner ohne WLAN).
// USAGE: flutter test integration_test/windows_smoke_test.dart -d windows

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/platform/channel_platform.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ChannelPlatform platform = ChannelPlatform(
    kind: DevicePlatform.windows,
    strings: () => stringsForLanguage('de'),
  );
  final Matcher refused = throwsA(isA<PlatformException>());

  /// Downloads-Ordner des Runners (Standard: im Benutzerprofil).
  File inDownloads(String name) =>
      File(p.join(Platform.environment['USERPROFILE']!, 'Downloads', name));

  testWidgets('Start: Leiste einrichten, App-Ordner, Gerätename', (_) async {
    await platform.ready();
    final Directory dir = await platform.dataDir();
    expect(dir.existsSync(), isTrue);
    expect(p.isWithin(Platform.environment['LOCALAPPDATA']!, dir.path), isTrue, reason: dir.path);
    expect(await platform.deviceName(), isNotEmpty);
  });

  testWidgets(
    'Schlüssel: schreiben, lesen, ersetzen, löschen; fremde oder kaputte Datei = Fehler',
    (_) async {
      const String key = 'smoke-test';
      await platform.secrets.delete(key);
      expect(await platform.secrets.read(key), isNull);
      await platform.secrets.write(key, 'eins');
      expect(await platform.secrets.read(key), 'eins');
      await platform.secrets.write(key, 'zwei ${'ä' * 5000}');
      expect(await platform.secrets.read(key), 'zwei ${'ä' * 5000}');

      // Datei unter anderem Namen (hex von `smoke-other`) öffnet sich nicht (Name = Entropie).
      final Directory secrets = Directory(p.join((await platform.dataDir()).path, 'secrets'));
      String hex(String s) =>
          s.codeUnits.map((int c) => c.toRadixString(16).padLeft(2, '0')).join();
      final File own = File(p.join(secrets.path, '${hex(key)}.dpapi'));
      expect(own.existsSync(), isTrue);
      expect(String.fromCharCodes(own.readAsBytesSync()), isNot(contains('zwei')));
      own.copySync(p.join(secrets.path, '${hex('smoke-other')}.dpapi'));
      await expectLater(platform.secrets.read('smoke-other'), refused);
      File(p.join(secrets.path, '${hex('smoke-broken')}.dpapi')).writeAsBytesSync(<int>[1, 2, 3]);
      await expectLater(platform.secrets.read('smoke-broken'), refused);

      await platform.secrets.delete(key);
      await platform.secrets.delete('smoke-other');
      await platform.secrets.delete('smoke-broken');
      await platform.secrets.delete('gibt-es-nicht');
      expect(await platform.secrets.read(key), isNull);
    },
  );

  testWidgets('Zwischenablage: Text setzen und lesen, nach Frist leeren; keine Bilder', (_) async {
    await platform.setClipboardText('hallo ✓');
    expect(
      await platform.readClipboard(),
      isA<SharedText>().having((SharedText t) => t.text, 'text', 'hallo ✓'),
    );

    await platform.setClipboardText('geheim');
    await platform.scheduleClipboardClear(const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await platform.readClipboard(), isNull);

    final Directory dir = await platform.dataDir();
    final File png = File(p.join(dir.path, 'smoke.png'))..writeAsBytesSync(<int>[0]);
    await expectLater(platform.setClipboardImage(png, mime: 'image/png'), refused);
    png.deleteSync();
  });

  testWidgets('Netz: Adressen mit Art und Präfix, kein Loopback', (_) async {
    final NetworkFacts facts = await platform.network();
    final String seen = facts.interfaces.map((i) => '${i.ip}=${i.transport.name}').join(', ');
    expect(facts.interfaces, isNotEmpty, reason: 'gemeldet: $seen');
    expect(facts.interfaces.where((i) => i.ip.startsWith('127.')), isEmpty);
    expect(facts.interfaces.every((i) => i.prefixLength != null), isTrue);
  });

  testWidgets('Speichern: ohne Überschreiben, als „aus dem Internet"; Unerlaubtes abgelehnt', (
    _,
  ) async {
    final Directory dir = await platform.dataDir();
    final File source = File(p.join(dir.path, 'smoke.txt'))..writeAsStringSync('inhalt');
    final String name = 'simpleshare-smoke-${DateTime.now().millisecondsSinceEpoch}.txt';
    final String second = name.replaceFirst('.txt', ' (2).txt');
    Future<void> save(File data, String name, SaveTarget target) =>
        platform.saveFile(data, name: name, mime: 'text/plain', target: target);

    await save(source, name, const SaveToDownloads());
    await save(source, name, const SaveToDownloads());
    expect(inDownloads(name).readAsStringSync(), 'inhalt');
    expect(inDownloads(second).readAsStringSync(), 'inhalt');
    expect(
      File('${inDownloads(name).path}:Zone.Identifier').readAsStringSync(),
      contains('ZoneId=3'),
    );
    inDownloads(name).deleteSync();
    inDownloads(second).deleteSync();

    final Directory chosen = Directory.systemTemp.createTempSync('simpleshare-smoke');
    await save(source, name, SaveToFolder(chosen.path));
    expect(File(p.join(chosen.path, name)).readAsStringSync(), 'inhalt');
    expect(chosen.listSync().map((e) => p.basename(e.path)), <String>[name], reason: 'kein Rest');

    // Name mit Pfad oder Gerätename (PLAN D26).
    await expectLater(save(source, r'..\' + name, const SaveToDownloads()), refused);
    await expectLater(save(source, 'a/b.txt', const SaveToDownloads()), refused);
    await expectLater(save(source, 'CON.txt', SaveToFolder(chosen.path)), refused);
    await expectLater(save(source, 'x.txt:strom', SaveToFolder(chosen.path)), refused);
    await expectLater(save(source, 'punkt.', SaveToFolder(chosen.path)), refused);
    // Quelle außerhalb des App-Ordners, auch über `..`.
    final String winIni = p.join(Platform.environment['WINDIR']!, 'win.ini');
    await expectLater(save(File(winIni), name, const SaveToDownloads()), refused);
    await expectLater(
      save(File(p.join(dir.path, '..', '..', 'x.txt')), name, const SaveToDownloads()),
      refused,
    );
    // Keine Galerie unter Windows (PLAN D31); Ordner fehlt oder relativ.
    await expectLater(save(source, name, const SaveToGallery()), refused);
    await expectLater(save(source, name, SaveToFolder(p.join(chosen.path, 'fehlt'))), refused);
    await expectLater(save(source, name, const SaveToFolder('relativ')), refused);
    expect(chosen.listSync().map((e) => p.basename(e.path)), <String>[name], reason: 'kein Rest');
    chosen.deleteSync(recursive: true);
    source.deleteSync();
  });

  testWidgets('Löschen wartet, bis ein anderer Zugriff die Datei schließt', (_) async {
    final Directory root = await Directory.systemTemp.createTemp('store');
    final LocalStore store = LocalStore(root);
    final String id = 'a' * 32;
    final File payload = store.outboxPayload(id);
    await payload.create(recursive: true);
    await payload.writeAsString('x');
    // WHY: Dart öffnet ohne FILE_SHARE_DELETE wie der Direkt-Server beim Senden.
    final RandomAccessFile reader = await payload.open();
    final Future<void> closing = Future<void>.delayed(
      const Duration(milliseconds: 60),
      reader.close,
    );
    await store.removeOutbox(id);
    await closing;
    expect(await payload.parent.exists(), isFalse);
    await root.delete(recursive: true);
  });

  testWidgets('Aufträge ohne Wirkung unter Windows antworten trotzdem', (_) async {
    await platform.applyBackground(
      const BackgroundPlan(pollMinutes: null, receiveService: false, readsWifiName: false),
    );
    await platform.setShareTargets(const <ShareTarget>[]);
    await platform.continueInBackground();
    await platform.requestNotifications();
    await platform.showNotice(const TextCopied('smoke', sender: 'Test'));
    await platform.cancelNotice('smoke');
    await platform.cancelNotice('gibt-es-nicht');
    await platform.showApp();
    await platform.leave();
  });

  testWidgets('Zweiter Aufruf: Datei und Zwischenablage gehen an diese Instanz', (_) async {
    final Directory dir = Directory.systemTemp.createTempSync('simpleshare-smoke');
    final File file = File(p.join(dir.path, 'ä😀.txt'))..writeAsStringSync('x');
    final Future<PlatformIntent> next = platform.intents.first.timeout(const Duration(seconds: 30));
    final Directory folder = Directory(p.join(dir.path, 'ordner'))..createSync();
    final ProcessResult run = await Process.run(Platform.resolvedExecutable, <String>[
      file.path,
      folder.path,
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final SharedFiles shared = (await next as ShareIntent).shared as SharedFiles;
    expect(shared.skipped, 1, reason: 'Ordner wird gemeldet, nicht still verworfen');
    final List<IncomingFile> files = shared.files;
    expect(files.single.name, 'ä😀.txt');
    expect(files.single.mime, 'text/plain');
    expect(File(files.single.path).readAsStringSync(), 'x');

    // Schreibgeschütztes Original: die Kopie muss Dart nach dem Einreihen löschen können.
    final File locked = File(p.join(dir.path, 'fest.txt'))..writeAsStringSync('y');
    expect((await Process.run('attrib', <String>['+R', locked.path])).exitCode, 0);
    final Future<PlatformIntent> lockedNext = platform.intents.first.timeout(
      const Duration(seconds: 30),
    );
    expect((await Process.run(Platform.resolvedExecutable, <String>[locked.path])).exitCode, 0);
    final IncomingFile copy =
        ((await lockedNext as ShareIntent).shared as SharedFiles).files.single;
    File(copy.path).deleteSync();
    await Process.run('attrib', <String>['-R', locked.path]);

    final Future<PlatformIntent> clip = platform.intents.first.timeout(const Duration(seconds: 30));
    final ProcessResult again = await Process.run(Platform.resolvedExecutable, <String>[
      '--send-clipboard',
    ]);
    expect(again.exitCode, 0, reason: '${again.stderr}');
    expect(await clip, isA<ClipboardIntent>());
    dir.deleteSync(recursive: true);
  });
}
