// WHAT: Format v2 des Link-Kopfs: Aufteilung in Chunks über mehrere Dateien und Prüfung beim Lesen.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';

final DateTime _t0 = DateTime.utc(2026, 12, 16);

LinkHead _head(List<LinkFile> files, {LinkKind kind = LinkKind.file, int? chunkSize}) => LinkHead(
  kind: kind,
  files: files,
  chunkSize: chunkSize ?? config.linkMinChunkBytes,
  createdAt: _t0,
  expiresAt: _t0.add(const Duration(days: 7)),
);

LinkFile _f(String name, int size) => LinkFile(name: name, mime: 'image/jpeg', size: size);

void main() {
  test('Jede Datei beginnt mit eigenem Chunk; Nummern laufen über alle Dateien', () {
    const int c = config.linkMinChunkBytes;
    final LinkHead head = _head(<LinkFile>[_f('a', c + 1), _f('leer', 0), _f('b', c)]);
    expect(
      head.chunks.map((LinkChunk k) => (k.index, k.file, k.offset, k.length, k.isLastOfFile)),
      <(int, int, int, int, bool)>[
        (0, 0, 0, c, false),
        (1, 0, c, 1, true),
        (2, 1, 0, 0, true),
        (3, 2, 0, c, true),
      ],
    );
    expect(head.chunkCount, 4);
    expect(head.size, 2 * c + 1);
  });

  test('Kopf übersteht Verschlüsseln und Lesen unverändert', () async {
    final LinkKeys keys = await LinkKeys.derive(randomBytes(32));
    final String linkId = randomId();
    final LinkHead head = _head(<LinkFile>[_f('a.jpg', 10), _f('b.jpg', 20)]);
    final LinkHead read = await openLinkHead(keys, linkId, await sealLinkHead(keys, linkId, head));
    expect(read.toJson(), head.toJson());
    expect(read.toJson()['v'], 2);
  });

  test('Grenzen: Zahl der Dateien, ZIP/Text genau eine Datei, Typlänge', () {
    expect(() => _head(<LinkFile>[]), throwsFormatException);
    expect(
      () => _head(List<LinkFile>.generate(config.linkMaxFiles + 1, (int i) => _f('f$i', 1))),
      throwsFormatException,
    );
    expect(
      _head(List<LinkFile>.generate(config.linkMaxFiles, (int i) => _f('f$i', 1))).chunkCount,
      config.linkMaxFiles,
    );
    for (final LinkKind kind in <LinkKind>[LinkKind.zip, LinkKind.text]) {
      expect(() => _head(<LinkFile>[_f('a', 1), _f('b', 1)], kind: kind), throwsFormatException);
    }
    expect(
      () => LinkFile(name: 'a', mime: 'x' * (config.linkMaxMimeLength + 1), size: 1),
      throwsFormatException,
    );
    expect(() => LinkFile(name: '', mime: '', size: 1), throwsFormatException);
    expect(
      () => _head(<LinkFile>[_f('a', config.linkMaxBytes), _f('b', 1)]),
      throwsFormatException,
      reason: 'Summe über 4 GiB',
    );
  });

  test('Lesen lehnt falsche Fassung, falsche Chunkzahl und kaputte Einträge ab', () {
    final Map<String, Object?> good = _head(<LinkFile>[_f('a', 1), _f('b', 2)]).toJson();
    expect(LinkHead.fromJson(good).files, hasLength(2));
    final List<Map<String, Object?>> bad = <Map<String, Object?>>[
      <String, Object?>{...good, 'v': 1},
      <String, Object?>{...good, 'chunkCount': 1},
      <String, Object?>{
        ...good,
        'files': <Object?>['a'],
      },
      <String, Object?>{
        ...good,
        'files': <Object?>[
          <String, Object?>{'name': 'a', 'mime': 'x', 'size': -1},
        ],
      },
      <String, Object?>{...good, 'files': 'a'},
    ];
    for (final Map<String, Object?> json in bad) {
      expect(() => LinkHead.fromJson(json), throwsA(isA<FormatException>()), reason: '$json');
    }
  });

  test('Chunk gilt nur unter seiner Nummer und mit seinem „letzter seiner Datei“', () async {
    final LinkKeys keys = await LinkKeys.derive(randomBytes(32));
    final String linkId = randomId();
    final Uint8List sealed = await sealLinkChunk(
      keys,
      linkId,
      3,
      isLast: true,
      plaintext: <int>[1, 2],
    );
    expect(await openLinkChunk(keys, linkId, 3, isLast: true, sealed: sealed), <int>[1, 2]);
    await expectLater(
      openLinkChunk(keys, linkId, 3, isLast: false, sealed: sealed),
      throwsA(isA<AeadException>()),
    );
    await expectLater(
      openLinkChunk(keys, linkId, 2, isLast: true, sealed: sealed),
      throwsA(isA<AeadException>()),
    );
  });
}
