// WHAT: Fehlerprotokoll: Nummer, Schwärzen, Drossel, Aufbewahrung, Datei (UX E1, E2).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';

void main() {
  DateTime now = DateTime.utc(2026, 12, 26, 10);
  setUp(() {
    now = DateTime.utc(2026, 12, 26, 10);
    ErrorLog.resetForTest(clock: () => now);
  });

  test('Nummer: 8 Zeichen ohne I, L, O, U; Eintrag trägt dieselbe Nummer', () {
    final String code = ErrorLog.record(StateError('kaputt'), StackTrace.current, flow: 'test');
    expect(code, matches(RegExp('^[0-9A-HJKMNP-TV-Z]{8}\$')));
    final ErrorEntry entry = ErrorLog.entries.single;
    expect(entry.code, code);
    expect(entry.kind, 'StateError');
    expect(entry.flow, 'test');
    expect(entry.message, contains('kaputt'));
    expect(entry.stack, contains('error_log_test.dart'));
  });

  test('Schwärzen: Adresse, URL, Pfad, IP, Kennung; Stack-Zeilen bleiben lesbar', () {
    const String raw =
        "FileSystemException: Cannot open file, path = '/storage/emulated/0/Urlaub/Foto.jpg' "
        'max@example.org https://dav.example.org/files/max@example.org/x?token=1 '
        'C:\\Users\\Max\\Bild.png 192.168.1.20 fe80::1c2b:3a 2001:db8:0:0:0:0:0:1 '
        'id 3f9a1c2b7d8e4f60a1b2c3d4e5f60718 um 10:14:13 '
        'package:simpleshare/ui/common.dart:51:7 _SimpleShareAppStateWithAVeryLongName';
    final String out = redact(raw);
    for (final String secret in <String>[
      'Urlaub',
      'Foto',
      'max@',
      'dav.example',
      'token',
      'Users',
      '192.168',
      'fe80',
      '2001:db8',
      '3f9a1c2b',
    ]) {
      expect(out, isNot(contains(secret)), reason: out);
    }
    expect(out, contains('package:simpleshare/ui/common.dart:51:7'));
    expect(out, contains('10:14:13'));
    expect(out, contains('_SimpleShareAppStateWithAVeryLongName'));
    expect(out, contains('FileSystemException: Cannot open file'));
    expect(
      redact("path = '/storage/0/Download/Max Mustermann Vertrag.pdf' (OS Error)"),
      "path = <pfad> (OS Error)",
    );
  });

  test('FormatException: nur die Meldung, nie der gelesene Text', () {
    ErrorLog.record(
      const FormatException('Unerwartetes Zeichen', '{"name": "Max'),
      null,
      flow: 'x',
    );
    expect(ErrorLog.entries.single.message, 'FormatException: Unerwartetes Zeichen');
  });

  test('Wiederholung: gleicher Fehler im selben Ablauf = derselbe Eintrag, nach 1 h neu', () {
    final String first = ErrorLog.record('Server 500', null, flow: 'sync');
    expect(ErrorLog.record('Server 500', null, flow: 'sync'), first);
    expect(ErrorLog.record('Server 500', null, flow: 'link'), isNot(first));
    now = now.add(config.errorLogRepeatWindow);
    expect(ErrorLog.record('Server 500', null, flow: 'sync'), isNot(first));
    expect(ErrorLog.entries, hasLength(3));
  });

  test('Drossel: höchstens N je Minute; jede gezeigte Nummer steht im Protokoll', () {
    for (int i = 0; i < config.errorLogPerMinute + 5; i++) {
      final String code = ErrorLog.record('Fehler $i', null, flow: 'schleife');
      expect(ErrorLog.entries.map((ErrorEntry e) => e.code), contains(code));
    }
    expect(ErrorLog.entries, hasLength(config.errorLogPerMinute));
    now = now.add(const Duration(minutes: 1));
    ErrorLog.record('später', null, flow: 'schleife');
    expect(ErrorLog.entries.last.message, 'später');
  });

  test('Aufbewahrung: alte Einträge fallen weg, höchstens N Einträge', () {
    ErrorLog.record('alt', null, flow: 'x');
    now = now.add(config.errorLogMaxAge);
    ErrorLog.record('neu', null, flow: 'x');
    expect(ErrorLog.entries.map((ErrorEntry e) => e.message), <String>['neu']);
    for (int i = 0; i < config.errorLogMaxEntries + 3; i++) {
      now = now.add(const Duration(minutes: 1));
      ErrorLog.record('e$i', null, flow: 'x');
    }
    expect(ErrorLog.entries, hasLength(config.errorLogMaxEntries));
    expect(ErrorLog.entries.last.message, 'e${config.errorLogMaxEntries + 2}');
  });

  test('Datei: Einträge vor dem Anhängen bleiben, nach Neustart wieder da', () async {
    final Directory dir = await Directory.systemTemp.createTemp('errlog');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}/errors.json');
    final String early = ErrorLog.record('vor dem Ordner', null, flow: 'start');
    await ErrorLog.attach(file);
    final String late = ErrorLog.record('danach', null, flow: 'sync');
    await ErrorLog.flush();

    await ErrorLog.attach(file); // zweites Mal (Neu laden): nichts doppelt
    await ErrorLog.flush();
    ErrorLog.resetForTest(clock: () => now);
    await ErrorLog.attach(file);
    expect(ErrorLog.entries.map((ErrorEntry e) => e.code), <String>[early, late]);
    expect(ErrorLog.export(), startsWith(late));
  });

  test('Beschädigte oder nicht schreibbare Datei: kein Fehler, Einträge im Speicher', () async {
    final Directory dir = await Directory.systemTemp.createTemp('errlog');
    addTearDown(() => dir.delete(recursive: true));
    final File broken = File('${dir.path}/errors.json')..writeAsStringSync('{kaputt');
    await ErrorLog.attach(broken);
    expect(ErrorLog.entries, isEmpty);
    // Ordner als Datei: Schreiben scheitert.
    await ErrorLog.attach(File(dir.path));
    ErrorLog.record('bleibt', null, flow: 'x');
    await ErrorLog.flush();
    expect(ErrorLog.entries.single.message, 'bleibt');
  });

  test('Schwärzen langer Texte: linear je Regel (100 KB unter 1 s)', () {
    for (final String long in <String>[
      'x' * 100000,
      'file:///${'a' * 100000}',
      'file:///${'a/' * 50000}',
      '/${'a' * 100000}',
      '${'1.' * 50000}1',
      'a:' * 50000,
      '"${'a' * 100000}',
      "path = 'a' " * 10000,
      'NSFilePath=a ' * 10000,
    ]) {
      final Stopwatch watch = Stopwatch()..start();
      final String out = redact('$long max@example.org https://a.b/c');
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)), reason: long.substring(0, 12));
      expect(out, isNot(contains('max@example.org')));
    }
  });

  test('Schwärzen: Rechnername aus Socket- und TLS-Fehlern', () {
    expect(
      redact('SocketException: Failed host lookup, address = dav.name.de, port = 443'),
      'SocketException: Failed host lookup, address = <host>, port = 443',
    );
    expect(redact('Handshake failed CN=dav.name.de'), 'Handshake failed CN=<name>');
  });

  test('Schwärzen: Pfade mit Leerzeichen/Apostroph, URL mit Zeichen davor', () {
    expect(
      redact(
        "FileSystemException: Cannot open file, path = '/home/max/Mama's Befund.pdf' "
        '(OS Error: No such file, errno = 2)',
      ),
      'FileSystemException: Cannot open file, path = <pfad> (OS Error: No such file, errno = 2)',
    );
    expect(
      redact('Error Domain=NSCocoaErrorDomain Code=4 NSFilePath=/Users/max/Befund Max.pdf, x'),
      'Error Domain=NSCocoaErrorDomain Code=4 NSFilePath=<pfad>', // WHY bis Zeilenende: Komma im Namen
    );
    expect(redact('1https://a.b/s/abc#k1'), '<url>');
    expect(
      redact('NSFilePath=/Users/max/Mustermann, Max Befund.pdf, NSUnderlyingError=x'),
      'NSFilePath=<pfad>, NSUnderlyingError=x',
    );
    expect(redact('subject=/O=Max Mustermann GmbH/CN=a.de'), 'subject=/O=<name>/CN=<name>');
  });

  test('Leeren: keine Einträge, auch nach Neustart', () async {
    final Directory dir = await Directory.systemTemp.createTemp('errlog');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}/errors.json');
    await ErrorLog.attach(file);
    ErrorLog.record('weg', null, flow: 'x');
    await ErrorLog.clear();
    ErrorLog.resetForTest(clock: () => now);
    await ErrorLog.attach(file);
    expect(ErrorLog.entries, isEmpty);
  });
}
