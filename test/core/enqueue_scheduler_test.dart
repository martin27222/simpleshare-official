// WHAT: Einreihen in die Outbox und Abruf-Zeitplan.
// WHY: beide sind die Anschlussstellen der Plattformen (Teilen-Ziel, Timer); ihre Regeln (PLAN D6, D10, D18, D28) müssen ohne Gerät prüfbar sein.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';
import 'package:simpleshare/core/sync/scheduler.dart';

import '../support/harness.dart';

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1, 12);
  DateTime clock() => t0;

  group('Text oder Link (D28)', () {
    const Map<String, ItemKind> cases = <String, ItemKind>{
      'https://example.org': ItemKind.link,
      '  http://example.org/a?b=c#d \n': ItemKind.link,
      'HTTPS://EXAMPLE.ORG': ItemKind.link,
      'Schau mal: https://example.org': ItemKind.text,
      'https://example.org und mehr': ItemKind.text,
      'https://a.example https://b.example': ItemKind.text,
      'ftp://example.org/datei': ItemKind.text,
      'mailto:jemand@example.org': ItemKind.text,
      'javascript:alert(1)': ItemKind.text,
      'file:///etc/passwd': ItemKind.text,
      'https://': ItemKind.text,
      'example.org': ItemKind.text,
      'Hallo Welt': ItemKind.text,
      '': ItemKind.text,
    };
    for (final MapEntry<String, ItemKind> c in cases.entries) {
      test('${jsonEncode(c.key)} → ${c.value.name}', () => expect(classifyText(c.key), c.value));
    }
  });

  group('Einreihen', () {
    late LocalStore store;
    setUp(() async => store = await tempStore());

    test('Text: Zwischenablage-Element an alle, Inhalt unverändert', () async {
      final String id = await enqueueText(store, ' Grüße 👋 ', clock: clock);
      final OutboxEntry entry = (await store.outboxEntry(id))!;
      expect(entry.meta.kind, ItemKind.text);
      expect(entry.meta.clipboard, isTrue);
      expect(entry.meta.target, isA<SendToAll>());
      expect(entry.meta.createdAt, t0);
      expect(entry.state, isNull);
      expect(utf8.decode(await store.outboxPayload(id).readAsBytes()), ' Grüße 👋 ');
    });

    test('Datei: Art folgt dem Typ; ohne Ziel wartet sie auf die Auswahl', () async {
      final String image = await enqueueFile(
        store,
        data: Stream<List<int>>.fromIterable(<List<int>>[
          <int>[1, 2],
          <int>[3],
        ]),
        name: 'Bild.png',
        mime: 'image/png',
        clock: clock,
      );
      final String file = await enqueueFile(
        store,
        data: const Stream<List<int>>.empty(),
        name: 'leer.pdf',
        mime: 'application/pdf',
        target: const SendToAll(),
        clock: clock,
      );
      final OutboxEntry imageEntry = (await store.outboxEntry(image))!;
      expect(imageEntry.meta.kind, ItemKind.image);
      expect(imageEntry.meta.clipboard, isFalse);
      expect(imageEntry.meta.target, isNull);
      expect(await store.outboxPayload(image).readAsBytes(), <int>[1, 2, 3]);
      expect((await store.outboxEntry(file))!.meta.kind, ItemKind.file);
      expect(await store.outboxPayload(file).length(), 0);
    });

    test('Ziel nachträglich wählen; unbekanntes Element → Fehler', () async {
      final String id = await enqueueFile(
        store,
        data: Stream<List<int>>.value(<int>[1]),
        name: 'a',
        mime: 'text/plain',
        clock: clock,
      );
      const String device = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      await chooseTarget(store, id, SendToDevices(const <String>[device]));
      final SendTarget? target = (await store.outboxEntry(id))!.meta.target;
      expect(target, isA<SendToDevices>());
      expect((target! as SendToDevices).deviceIds, <String>[device]);
      await expectLater(
        chooseTarget(store, 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', const SendToAll()),
        throwsStateError,
      );
    });
  });

  group('Abruf-Zeitplan (D10)', () {
    Duration? delay(DevicePlatform p, {required bool open, required int? minutes}) =>
        pollDelay(platform: p, appOpen: open, intervalMinutes: minutes);

    test('Android: offen alle 5 s – auch wenn der Hintergrund-Abruf aus ist', () {
      expect(delay(DevicePlatform.android, open: true, minutes: 15), config.androidForegroundPoll);
      expect(
        delay(DevicePlatform.android, open: true, minutes: null),
        config.androidForegroundPoll,
      );
    });

    test('Android im Hintergrund: gewähltes Intervall oder kein Timer', () {
      expect(delay(DevicePlatform.android, open: false, minutes: 30), const Duration(minutes: 30));
      expect(delay(DevicePlatform.android, open: false, minutes: null), isNull);
    });

    test('Desktop: gewähltes Intervall, egal ob offen', () {
      for (final DevicePlatform p in <DevicePlatform>[DevicePlatform.macos, DevicePlatform.linux]) {
        expect(delay(p, open: true, minutes: 1), const Duration(minutes: 1));
        expect(delay(p, open: false, minutes: 60), const Duration(minutes: 60));
        expect(delay(p, open: true, minutes: null), isNull);
      }
    });

    test('nicht wählbares Intervall → Fehler statt stiller Korrektur', () {
      expect(() => delay(DevicePlatform.android, open: false, minutes: 5), throwsArgumentError);
      expect(() => delay(DevicePlatform.linux, open: false, minutes: 30), throwsArgumentError);
    });
  });

  group('Tagescheck (D18)', () {
    test('nie gelaufen oder mindestens einen Tag her → fällig', () {
      expect(dailyCheckDue(lastCheck: null, now: t0), isTrue);
      expect(
        dailyCheckDue(lastCheck: t0, now: t0.add(const Duration(hours: 23, minutes: 59))),
        isFalse,
      );
      expect(dailyCheckDue(lastCheck: t0, now: t0.add(const Duration(hours: 24))), isTrue);
    });
  });

  group('Outbox einreihen', () {
    test('Abbruch beim Schreiben hinterlässt keinen Ordner', () async {
      final LocalStore store = LocalStore(await tempDir());
      final Stream<List<int>> broken = Stream<List<int>>.error(const FileSystemException('voll'));
      await expectLater(
        enqueueFile(store, data: broken, name: 'a', mime: 'text/plain', clock: clock),
        throwsA(isA<FileSystemException>()),
      );
      final Directory outbox = Directory(p.join(store.root.path, 'outbox'));
      expect(outbox.listSync(), isEmpty);
    });

    test('Eigene Datei (ZIP, D43) wird verschoben, nicht kopiert', () async {
      final LocalStore store = LocalStore(await tempDir());
      final File zip = await File(p.join(store.root.path, 'x.zip')).writeAsBytes(<int>[1, 2]);
      final String id = await enqueueOwnedFile(
        store,
        file: zip,
        name: 'x.zip',
        mime: 'application/zip',
        clock: clock,
      );
      expect(zip.existsSync(), isFalse);
      expect(await store.outboxPayload(id).readAsBytes(), <int>[1, 2]);
      expect((await store.outboxEntry(id))!.meta.target, isNull);
    });
  });
}
