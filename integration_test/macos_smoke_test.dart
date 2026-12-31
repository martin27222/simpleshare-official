// WHAT: Prüflauf der Swift-Seite auf einem echten Mac (CI: `.github/workflows/macos.yml`).
// WHY: Swift lässt sich nur auf macOS übersetzen und ausführen; dieser Lauf ruft jede Methode des Kanals auf, die ohne Nutzer-Dialog auskommt, in der echten App mit Sandbox.
// USAGE: flutter test integration_test/macos_smoke_test.dart -d macos

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/platform/channel_platform.dart';

/// 1×1 Pixel, PNG.
const String _pixelPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ChannelPlatform platform = ChannelPlatform(
    kind: DevicePlatform.macos,
    strings: () => stringsForLanguage('de'),
  );

  /// In der Sandbox zeigt `HOME` auf den Container; `Downloads` darin führt zum echten Ordner.
  File inDownloads(String name) => File(p.join(Platform.environment['HOME']!, 'Downloads', name));

  testWidgets('Start: Menüleiste und Tastenkürzel einrichten, Ordner, Gerätename', (_) async {
    await platform.ready();
    final Directory dir = await platform.dataDir();
    expect(dir.existsSync(), isTrue);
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

  testWidgets('Zwischenablage: Text und Bild setzen und lesen, nach Frist leeren', (_) async {
    await platform.setClipboardText('hallo');
    expect(
      await platform.readClipboard(),
      isA<SharedText>().having((t) => t.text, 'text', 'hallo'),
    );

    final Directory dir = await platform.dataDir();
    final File png = File(p.join(dir.path, 'smoke.png'))..writeAsBytesSync(base64Decode(_pixelPng));
    await platform.setClipboardImage(png, mime: 'image/png');
    png.deleteSync();
    final Shared? image = await platform.readClipboard();
    expect(image, isA<SharedFiles>().having((f) => f.fromClipboard, 'fromClipboard', isTrue));
    final IncomingFile copy = (image! as SharedFiles).files.single;
    expect(copy.mime, 'image/png');
    expect(File(copy.path).lengthSync(), greaterThan(0));
    File(copy.path).deleteSync();

    await platform.setClipboardText('geheim');
    await platform.scheduleClipboardClear(const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await platform.readClipboard(), isNull);
  });

  testWidgets('Netz: mindestens eine Adresse an WLAN oder Kabel', (_) async {
    // Die Beobachtung des Netzes braucht nach dem Start einen Moment.
    NetworkFacts facts = await platform.network();
    for (int i = 0; i < 20 && facts.interfaces.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      facts = await platform.network();
    }
    final String seen = facts.interfaces.map((i) => '${i.ip}=${i.transport.name}').join(', ');
    expect(
      facts.interfaces.where(
        (i) => i.transport == Transport.wifi || i.transport == Transport.ethernet,
      ),
      isNotEmpty,
      reason: 'gemeldet: $seen',
    );
  });

  testWidgets('Speichern: Downloads ohne Überschreiben; Unerlaubtes wird abgelehnt', (_) async {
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

    final Matcher refused = throwsA(isA<PlatformException>());
    // Name mit Pfad (PLAN D26).
    await expectLater(save(source, '../$name', const SaveToDownloads()), refused);
    // Quelle außerhalb des App-Ordners.
    await expectLater(save(File('/etc/hosts'), name, const SaveToDownloads()), refused);
    // Keine Galerie auf dem Mac (PLAN D31).
    await expectLater(save(source, name, const SaveToGallery()), refused);
    // Kennung, die kein Lesezeichen ist.
    await expectLater(save(source, name, const SaveToFolder('unsinn')), refused);
    source.deleteSync();
  });

  testWidgets('Aufträge ohne Wirkung auf dem Mac antworten trotzdem', (_) async {
    await platform.applyBackground(
      const BackgroundPlan(pollMinutes: null, receiveService: false, readsWifiName: false),
    );
    await platform.setShareTargets(const <ShareTarget>[]);
    await platform.continueInBackground();
    await platform.cancelNotice('gibt-es-nicht');
    // Zuletzt: `leave` darf die App verbergen.
    await platform.showApp();
    await platform.leave();
  });
}
