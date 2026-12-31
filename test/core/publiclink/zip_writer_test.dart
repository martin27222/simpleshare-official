// WHAT: ZIP-Schreiber: Ergebnis muss ein Standard-Werkzeug (Python zipfile) fehlerfrei lesen.
// WHY: Python: unabhängige, verbreitete Umsetzung; fehlt sie, wird übersprungen (mit Hinweis).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/publiclink/zip_writer.dart';

Future<String?> _pythonList(File zip) async {
  try {
    final ProcessResult r = await Process.run('python3', <String>[
      '-I',
      '-c',
      'import sys,zipfile\n'
          'z=zipfile.ZipFile(sys.argv[1])\n'
          'assert z.testzip() is None\n'
          'for i in z.infolist(): print(i.filename, i.file_size, i.compress_type, '
          'z.read(i)[:8].decode("utf-8","replace"), sep="|")',
      zip.path,
    ]);
    if (r.exitCode != 0) {
      fail('python: ${r.stderr}');
    }
    return r.stdout as String;
  } on ProcessException {
    return null;
  }
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('zip_test'));
  tearDown(() => dir.delete(recursive: true));

  test('Dateien und Ordner (rekursiv, UTF-8-Namen); Deflate nur für Unkomprimiertes', () async {
    final Directory folder = await Directory(p.join(dir.path, 'Ordner')).create();
    await File(p.join(folder.path, 'notiz.txt')).writeAsString('hallo ' * 1000);
    await Directory(p.join(folder.path, 'leer')).create();
    await Directory(p.join(folder.path, 'unter')).create();
    await File(p.join(folder.path, 'unter', 'bild.jpg')).writeAsString('JPEGDATA');
    final File single = await File(p.join(dir.path, 'Grüße.md')).writeAsString('ä');
    final File empty = await File(p.join(dir.path, 'leer.txt')).create();

    final List<ZipEntrySource> entries = await collectZipEntries(<ZipInput>[
      for (final FileSystemEntity e in <FileSystemEntity>[folder, single, empty])
        ZipInput(path: e.path, name: p.basename(e.path)),
    ]);
    final File zip = File(p.join(dir.path, 'out.zip'));
    final int size = await writeZip(entries, zip);
    expect(size, await zip.length());

    final String? listing = await _pythonList(zip);
    if (listing == null) {
      markTestSkipped('python3 fehlt – ZIP nicht unabhängig geprüft');
      return;
    }
    final List<String> lines = listing.split('\n')..removeLast();
    expect(lines, <String>[
      'Ordner/|0|0|',
      'Ordner/leer/|0|0|',
      'Ordner/notiz.txt|6000|8|hallo ha',
      'Ordner/unter/|0|0|',
      'Ordner/unter/bild.jpg|8|0|JPEGDATA',
      'Grüße.md|2|8|ä',
      'leer.txt|0|8|',
    ]);
  });

  test('Verknüpfungen werden nicht mitgenommen', () async {
    final Directory folder = await Directory(p.join(dir.path, 'f')).create();
    final File secret = await File(p.join(dir.path, 'geheim.txt')).writeAsString('x');
    await Link(p.join(folder.path, 'link.txt')).create(secret.path);
    final List<ZipEntrySource> entries = await collectZipEntries(<ZipInput>[
      ZipInput(path: folder.path, name: 'f'),
    ]);
    expect(entries.map((ZipEntrySource e) => e.zipPath), <String>['f/']);
  });

  test('gleicher Name zweimal → „ (2)"; Pfadteile im Namen werden entfernt', () async {
    final File x1 = await File(p.join(dir.path, 'a')).writeAsString('1');
    final File x2 = await File(p.join(dir.path, 'b')).writeAsString('2');
    final List<ZipEntrySource> entries = await collectZipEntries(<ZipInput>[
      ZipInput(path: x1.path, name: 'x.txt'),
      ZipInput(path: x2.path, name: '../../x.txt'),
    ]);
    expect(entries.map((ZipEntrySource e) => e.zipPath), <String>['x.txt', 'x (2).txt']);
  });

  test(
    'Namen im Ordner: jeder Teil bereinigt (Backslash, Richtungszeichen); Pipe übersprungen',
    () async {
      final Directory folder = await Directory(p.join(dir.path, 'src', 'sub'))
          .create(recursive: true);
      await File(p.join(dir.path, 'src', r'..\..\evil.txt')).writeAsString('x');
      await File(p.join(folder.path, 'a\u202egpj.exe')).writeAsString('y');
      final ProcessResult fifo = await Process.run('mkfifo', <String>[p.join(folder.path, 'pipe')]);
      expect(fifo.exitCode, 0);
      final List<ZipEntrySource> entries = await collectZipEntries(<ZipInput>[
        ZipInput(path: p.join(dir.path, 'src'), name: 'src'),
      ]);
      expect(entries.map((ZipEntrySource e) => e.zipPath), <String>[
        'src/',
        'src/evil.txt',
        'src/sub/',
        'src/sub/agpj.exe',
      ]);
    },
    testOn: 'linux',
  );
}
