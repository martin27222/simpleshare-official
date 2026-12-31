// WHAT: Debug-Log (UX E4, cc bei Bedarf § Fehlerbehandlung/Logging): aus als Standard, 24 h an, dann gelöscht, höchstens 2 MB, geschwärzt.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/debug_log.dart';
import 'package:simpleshare/core/log.dart';

import '../support/harness.dart';

void main() {
  late DateTime now;
  late Directory dir;
  File log() => File('${dir.path}/debug.log');
  File state() => File('${dir.path}/debug_until.txt');

  setUp(() async {
    Log.redirect((_) {}); // WHY: sonst stünden 2000 Zeilen Fülltext in der Testausgabe.
    addTearDown(Log.resetSink);
    now = DateTime.utc(2026, 12, 29, 13, 12);
    DebugLog.resetForTest(clock: () => now);
    dir = await tempDir();
    await DebugLog.attach(dir);
  });

  test('Aus als Standard: nichts wird geschrieben', () async {
    Log.d('t', 'x');
    await DebugLog.flush();
    expect(DebugLog.until, isNull);
    expect(log().existsSync(), isFalse);
    expect(await DebugLog.export(), '');
  });

  test('An: Zeilen mit Zeit, geschwärzt; Ende nach 24 h', () async {
    await DebugLog.start();
    expect(DebugLog.until, now.add(config.debugLogDuration));
    Log.d('net', 'an 192.168.1.20 von /home/max/a.txt "Bild.png"');
    final String text = await DebugLog.export();
    expect(text, startsWith('2026-12-29T13:12:00.000Z [net] an <ip> von <pfad> "<text>"'));
    expect(text, isNot(contains('192.168')));
    expect(text, isNot(contains('max')));
  });

  test('Nach 24 h: aus und beide Dateien gelöscht, beim nächsten Eintrag', () async {
    await DebugLog.start();
    Log.d('t', 'vorher');
    await DebugLog.flush();
    now = now.add(config.debugLogDuration);
    expect(DebugLog.until, isNull);
    Log.d('t', 'nachher');
    await DebugLog.flush();
    expect(log().existsSync(), isFalse);
    expect(state().existsSync(), isFalse);
    expect(await DebugLog.export(), '');
  });

  test('Abgelaufen beim Start: gelöscht; unlesbares Ende: aus', () async {
    await DebugLog.start();
    Log.d('t', 'x');
    await DebugLog.flush();
    now = now.add(const Duration(days: 2));
    await DebugLog.attach(dir);
    expect(log().existsSync(), isFalse);
    expect(state().existsSync(), isFalse);

    state().writeAsStringSync('kein Datum');
    await DebugLog.attach(dir);
    expect(DebugLog.until, isNull);
    Log.d('t', 'x');
    await DebugLog.flush();
    expect(log().existsSync(), isFalse);
  });

  test('Neustart innerhalb der 24 h: bleibt an', () async {
    await DebugLog.start();
    now = now.add(const Duration(hours: 23));
    DebugLog.resetForTest(clock: () => now);
    await DebugLog.attach(dir);
    expect(DebugLog.until, isNotNull);
  });

  test('Über 2 MB: die neuere Hälfte bleibt, ab Zeilenanfang', () async {
    await DebugLog.start();
    final String filler = 'x' * 990;
    final int lines = config.debugLogMaxBytes ~/ 1000 + 50;
    for (int i = 0; i < lines; i++) {
      Log.d('t', '$i $filler');
      if (i % 100 == 99) {
        await DebugLog.flush(); // WHY: wie im Betrieb; ein Stoß ohne Pause trifft die Puffergrenze
      }
    }
    await DebugLog.flush();
    final int size = log().lengthSync();
    expect(size, lessThanOrEqualTo(config.debugLogMaxBytes));
    expect(size, greaterThan(config.debugLogMaxBytes ~/ 4));
    final String text = log().readAsStringSync();
    expect(text, startsWith('2026-'));
    expect(text, contains('[t] ${lines - 1} '));
    expect(text, isNot(contains('[t] 0 ')));
  });

  test('Leeren: Inhalt weg, bleibt an; Aus: gelöscht', () async {
    await DebugLog.start();
    Log.d('t', 'a');
    await DebugLog.clear();
    expect(await DebugLog.export(), '');
    Log.d('t', 'b');
    expect(await DebugLog.export(), contains('[t] b'));
    await DebugLog.stop();
    expect(DebugLog.until, isNull);
    expect(log().existsSync(), isFalse);
    expect(state().existsSync(), isFalse);
  });

  test('Ordner weg: Schreiben wirft nie', () async {
    await DebugLog.start();
    dir.deleteSync(recursive: true);
    expect(() => Log.d('t', 'x'), returnsNormally);
    await DebugLog.flush();
    dir.createSync();
  });

  test(
    'Ohne gültiges Ende beim Start: Log gelöscht (fehlt, unlesbar, weiter als 24 h voraus)',
    () async {
      for (final String? end in <String?>[null, 'kein Datum', '2099-01-01T00:00:00.000Z']) {
        log().writeAsStringSync('alte Zeile\n');
        if (end == null) {
          if (state().existsSync()) state().deleteSync();
        } else {
          state().writeAsStringSync(end);
        }
        await DebugLog.attach(dir);
        expect(DebugLog.until, isNull, reason: '$end');
        expect(log().existsSync(), isFalse, reason: '$end');
        expect(state().existsSync(), isFalse, reason: '$end');
      }
    },
  );

  test('Aus und sofort wieder an: bleibt an, Zustand auf der Platte', () async {
    await DebugLog.start();
    final Future<void> off = DebugLog.stop();
    final Future<void> on = DebugLog.start();
    await Future.wait(<Future<void>>[off, on]);
    expect(DebugLog.until, isNotNull);
    expect(state().existsSync(), isTrue);
  });

  test('Neu an nach Ablauf ohne weiteren Eintrag: alte Zeilen weg', () async {
    await DebugLog.start();
    Log.d('t', 'alt');
    await DebugLog.flush();
    now = now.add(const Duration(days: 5));
    await DebugLog.start();
    expect(await DebugLog.export(), isNot(contains('alt')));
  });

  test('Zeile: nur die erste (Quelltext einer FormatException), gekürzt', () async {
    await DebugLog.start();
    Log.d('t', '${const FormatException('kaputt', 'Datei.pdf geheim', 3)}');
    Log.d('t', 'y' * (config.debugLogMaxLine * 3));
    final String text = await DebugLog.export();
    expect(text, contains('kaputt'));
    expect(text, isNot(contains('Datei.pdf')));
    expect(text.split('\n')[1].length, lessThan(config.debugLogMaxLine + 40));
  });

  test('Kürzen erst nach dem Schwärzen: Anführungszeichen über der Grenze bleibt geschwärzt', () {
    final String line = '${'y' * (config.debugLogMaxLine - 10)} "Geheimer Inhalt von Max"';
    expect(debugLogLine(line), isNot(contains('Geheim')));
  });

  test('Stoß ohne Pause: Puffer begrenzt, Hinweis auf verworfene Zeilen', () async {
    await DebugLog.start();
    for (int i = 0; i < 2000; i++) {
      Log.d('t', '$i ${'x' * 990}');
    }
    final String text = await DebugLog.export();
    expect(text.length, lessThan(config.debugLogMaxBytes ~/ 4 + 2000));
    expect(text, contains('(Zeilen verworfen: Puffer voll)'));
  });
}
