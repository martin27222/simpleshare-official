// WHAT: Was aus geteilten Dateien wird: mehrere Dateien einzeln, Ordner/sehr viele Dateien als ZIP.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/link_payload.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('payload_test'));
  tearDown(() => dir.delete(recursive: true));

  Future<LinkSource> file(String name, int size, {String? mime}) async {
    final File f = await File(p.join(dir.path, '${dir.listSync().length}-$name')).create();
    await f.writeAsBytes(List<int>.filled(size, 7));
    return LinkSource(path: f.path, name: name, mime: mime);
  }

  Future<LinkPayload> prepare(List<LinkSource> sources) =>
      prepareLinkPayload(LinkFiles(sources), dir, DateTime.utc(2026, 12, 16, 8, 5));

  test('Mehrere Dateien → einzeln, gleiche Namen eindeutig, nichts Temporäres', () async {
    final LinkPayload payload = await prepare(<LinkSource>[
      await file('foto.jpg', 3, mime: 'image/jpeg'),
      await file('foto.jpg', 4, mime: 'image/jpeg'),
      await file('notiz.txt', 0),
    ]);
    expect(payload.kind, LinkKind.file);
    expect(payload.temporary, isFalse);
    expect(payload.parts.map((LinkPart x) => x.meta.toJson()), <Map<String, Object?>>[
      <String, Object?>{'name': 'foto.jpg', 'mime': 'image/jpeg', 'size': 3},
      <String, Object?>{'name': 'foto (2).jpg', 'mime': 'image/jpeg', 'size': 4},
      <String, Object?>{'name': 'notiz.txt', 'mime': 'application/octet-stream', 'size': 0},
    ]);
    expect(payload.name, 'foto.jpg +2');
    expect(payload.size, 7);
    await payload.discard();
    expect(payload.parts.every((LinkPart x) => x.file.existsSync()), isTrue);
  });

  test('Eine Datei → wie bisher', () async {
    final LinkPayload payload = await prepare(<LinkSource>[await file('a.pdf', 5)]);
    expect(payload.kind, LinkKind.file);
    expect(payload.name, 'a.pdf');
    expect(payload.parts.single.meta.size, 5);
  });

  test('Ordner dabei → ein ZIP', () async {
    final Directory folder = await Directory(p.join(dir.path, 'Urlaub')).create();
    await File(p.join(folder.path, 'x.txt')).writeAsString('x');
    final LinkPayload payload = await prepare(<LinkSource>[
      await file('a.txt', 1),
      LinkSource(path: folder.path, name: 'Urlaub'),
    ]);
    expect(payload.kind, LinkKind.zip);
    expect(payload.temporary, isTrue);
    expect(payload.parts.single.meta.mime, 'application/zip');
    final File zip = payload.parts.single.file;
    await payload.discard();
    expect(zip.existsSync(), isFalse);
  });

  test('Mehr als config.linkMaxFiles Dateien → ein ZIP', () async {
    final List<LinkSource> many = <LinkSource>[
      for (int i = 0; i <= config.linkMaxFiles; i++) await file('f$i.txt', 1),
    ];
    final LinkPayload payload = await prepare(many);
    expect(payload.kind, LinkKind.zip);
    expect(payload.name, matches(RegExp(r'^simpleshare-\d{8}-\d{4}\.zip$')));
    await payload.discard();
  });

  test('Text → eine temporäre Datei', () async {
    final LinkPayload payload = await prepareLinkPayload(
      const LinkText('hallo'),
      dir,
      DateTime.utc(2026),
    );
    expect(payload.kind, LinkKind.text);
    expect(payload.parts.single.meta.size, 5);
    await payload.discard();
  });
}
