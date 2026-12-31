// WHAT: Prüflauf der C++-Seite (`linux/runner/`) in der echten Linux-App (CI: `.github/workflows/android.yml`, Schritt „Linux-Prüflauf"; Ablauf dort: `tool/linux_smoke.sh`).
// WHY: Unit-Tests sehen nur den Nachbau der Plattform; dieser Lauf ruft jede Methode des Kanals auf, die ohne Nutzer-Dialog auskommt.
// Nicht prüfbar hier: Drop, Leiste, Benachrichtigungen sichtbar, Wayland (läuft unter X11/Xvfb).
// USAGE: tool/linux_smoke.sh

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
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/platform/channel_platform.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ChannelPlatform platform = ChannelPlatform(
    kind: DevicePlatform.linux,
    strings: () => stringsForLanguage('de'),
  );

  /// `tool/linux_smoke.sh` richtet `~/Downloads` als Downloads-Ordner ein (`user-dirs.dirs`).
  File inDownloads(String name) => File(p.join(Platform.environment['HOME']!, 'Downloads', name));

  testWidgets('Start: Leiste einrichten, Ordner nur für den Nutzer, Gerätename', (_) async {
    await platform.ready();
    final Directory dir = await platform.dataDir();
    expect(dir.existsSync(), isTrue);
    expect(dir.statSync().mode & 0x1FF, 0x1C0, reason: 'Rechte 0700');
    expect(await platform.deviceName(), isNotEmpty);
  });

  testWidgets('Schlüsselbund: schreiben, lesen, ersetzen, löschen', (_) async {
    const String key = 'smoke-test';
    await platform.secrets.delete(key);
    expect(await platform.secrets.read(key), isNull);
    await platform.secrets.write(key, 'eins');
    expect(await platform.secrets.read(key), 'eins');
    await platform.secrets.write(key, 'zwei');
    expect(await platform.secrets.read(key), 'zwei');
    await platform.secrets.delete(key);
    expect(await platform.secrets.read(key), isNull);
  });

  testWidgets('Zwischenablage: Text setzen und lesen, nach Frist leeren; keine Bilder', (_) async {
    await platform.setClipboardText('hallo');
    expect(
      await platform.readClipboard(),
      isA<SharedText>().having((t) => t.text, 'text', 'hallo'),
    );

    await platform.setClipboardText('geheim');
    await platform.scheduleClipboardClear(const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await platform.readClipboard(), isNull);

    final Directory dir = await platform.dataDir();
    final File png = File(p.join(dir.path, 'smoke.png'))..writeAsBytesSync(<int>[0]);
    await expectLater(
      platform.setClipboardImage(png, mime: 'image/png'),
      throwsA(isA<PlatformException>()),
    );
    png.deleteSync();
  });

  testWidgets('Netz: Adressen mit Art, kein Loopback', (_) async {
    final NetworkFacts facts = await platform.network();
    final String seen = facts.interfaces.map((i) => '${i.ip}=${i.transport.name}').join(', ');
    expect(facts.interfaces, isNotEmpty, reason: 'gemeldet: $seen');
    expect(facts.interfaces.where((i) => i.ip.startsWith('127.')), isEmpty);
  });

  testWidgets('Speichern: Downloads und Ordner ohne Überschreiben; Unerlaubtes abgelehnt', (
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
    inDownloads(name).deleteSync();
    inDownloads(second).deleteSync();

    final Directory chosen = Directory.systemTemp.createTempSync('simpleshare-smoke');
    await save(source, name, SaveToFolder(chosen.path));
    expect(File(p.join(chosen.path, name)).readAsStringSync(), 'inhalt');
    expect(chosen.listSync().map((e) => p.basename(e.path)), <String>[name], reason: 'kein Rest');
    chosen.deleteSync(recursive: true);

    final Matcher refused = throwsA(isA<PlatformException>());
    // Name mit Pfad (PLAN D26).
    await expectLater(save(source, '../$name', const SaveToDownloads()), refused);
    // Quelle außerhalb des App-Ordners, auch über `..`.
    await expectLater(save(File('/etc/hosts'), name, const SaveToDownloads()), refused);
    await expectLater(
      save(File(p.join(dir.path, '..', '..', '..', 'etc', 'hosts')), name, const SaveToDownloads()),
      refused,
    );
    // Keine Galerie unter Linux (PLAN D31).
    await expectLater(save(source, name, const SaveToGallery()), refused);
    // Ordner, den es nicht gibt, oder kein absoluter Pfad.
    await expectLater(save(source, name, const SaveToFolder('/gibt/es/nicht')), refused);
    await expectLater(save(source, name, const SaveToFolder('relativ')), refused);
    source.deleteSync();
  });

  testWidgets('Aufträge ohne Wirkung unter Linux antworten trotzdem', (_) async {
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

  testWidgets('Teilen per Aufruf: Dateiname ohne gültiges UTF-8 kommt mit Ersatzzeichen an', (
    _,
  ) async {
    final Directory dir = Directory.systemTemp.createTempSync('simpleshare-smoke');
    final Future<PlatformIntent> next = platform.intents.first.timeout(const Duration(seconds: 30));
    // WHY über die Shell: Dart-Pfade sind Strings, ein Name aus rohen Bytes geht nur so.  Der
    // zweite Aufruf reicht die Datei an diese laufende Instanz weiter (`my_application_open`).
    final ProcessResult run = await Process.run('sh', <String>[
      '-c',
      r'''f="$1/$(printf 'b\377.txt')"; printf x > "$f"; "$0" "$f"''',
      Platform.resolvedExecutable,
      dir.path,
    ]);
    expect(run.exitCode, 0, reason: '${run.stderr}');
    final PlatformIntent intent = await next;
    final List<IncomingFile> files = ((intent as ShareIntent).shared as SharedFiles).files;
    expect(files.single.name, 'b\uFFFD.txt');
    expect(File(files.single.path).readAsStringSync(), 'x');
    dir.deleteSync(recursive: true);
  });

  // Zuletzt: sperrt den Schlüsselbund bis zum Ende des Laufs.
  testWidgets('Schlüsselbund gesperrt, Entsperren scheitert: Fehler statt „nichts da“', (_) async {
    const String key = 'smoke-locked';
    await platform.secrets.write(key, 'wert');
    final ProcessResult lock = await Process.run('gdbus', <String>[
      'call', '--session', '--dest', 'org.freedesktop.secrets', //
      '--object-path', '/org/freedesktop/secrets',
      '--method', 'org.freedesktop.Secret.Service.Lock',
      "['/org/freedesktop/secrets/aliases/default']",
    ]);
    expect(lock.exitCode, 0, reason: '${lock.stderr}');
    // Ohne Bildschirm-Dialog scheitert das Entsperren wie ein Abbruch durch den Nutzer.
    await expectLater(
      platform.secrets.read(key).timeout(const Duration(seconds: 30)),
      throwsA(isA<PlatformException>()),
    );
  });
}
