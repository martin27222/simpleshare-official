// WHAT: Format eines „Link für andere" (PLAN_PUBLIC_LINKS §3): Schlüssel, Kopf, Chunks, Pfade, Eintrag.
// WHY: eigenes Modul: Die Entschlüsselungsseite im Browser liest genau diese Bytes; jede Änderung hier muss dort gleich erfolgen (assets/publiclink/index.html).

import 'dart:convert';
import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/paths.dart';

/// Präfix aller Link-Formate.  WHY eigenes Präfix: kein Link-Chiffrat passt je in die Gruppe.
const String linkFormatPrefix = 'ssl/v1';

/// WHY 2: Kopf mit Dateiliste (mehrere Dateien einzeln statt ZIP).  Alte Links lesen weiter mit
/// ihrer eigenen Kopie der Seite (L6).
const int linkFormatVersion = 2;

/// Was der Empfänger bekommt (L14): Dateien wie sie sind, ein ZIP (Ordner) oder Text.
enum LinkKind { file, zip, text }

/// Aus dem Schlüssel im Link abgeleitete Teilschlüssel (L3).
/// WHY zwei: der Kopf nutzt Zufalls-Nonces, die Chunks Zähler-Nonces; getrennte Schlüssel
/// schließen jede Überschneidung aus.
class LinkKeys {
  const LinkKeys._(this.head, this.data);

  final Uint8List head;
  final Uint8List data;

  static Future<LinkKeys> derive(Uint8List linkKey) async {
    if (linkKey.length != aeadKeyBytes) {
      throw ArgumentError.value(linkKey.length, 'linkKey', 'muss 32 Byte lang sein');
    }
    return LinkKeys._(
      await hkdfSha256(keyMaterial: linkKey, info: utf8Bytes('$linkFormatPrefix/head')),
      await hkdfSha256(keyMaterial: linkKey, info: utf8Bytes('$linkFormatPrefix/data')),
    );
  }
}

/// Eine Datei im Link, wie der Empfänger sie speichert.
class LinkFile {
  LinkFile({required this.name, required this.mime, required this.size}) {
    if (name.isEmpty || name.length > config.maxNameLength) {
      throw const FormatException('Name leer oder zu lang');
    }
    if (mime.length > config.linkMaxMimeLength) {
      throw const FormatException('Typ zu lang');
    }
    if (size < 0 || size > config.linkMaxBytes) {
      throw const FormatException('Größe außerhalb der Grenzen');
    }
  }

  factory LinkFile.fromJson(Map<String, Object?> json) => LinkFile(
    name: readField<String>(json, 'name'),
    mime: readField<String>(json, 'mime'),
    size: readField<int>(json, 'size'),
  );

  final String name;
  final String mime;
  final int size;

  Map<String, Object?> toJson() => <String, Object?>{'name': name, 'mime': mime, 'size': size};
}

/// Ein Chunk im Link: Nummer über alle Dateien, Datei, Lage in der Datei.
class LinkChunk {
  const LinkChunk({
    required this.index,
    required this.file,
    required this.offset,
    required this.length,
    required this.isLastOfFile,
  });

  final int index;
  final int file;
  final int offset;
  final int length;
  final bool isLastOfFile;
}

/// Inhalt von `head.bin` (verschlüsselt).  Jede Datei beginnt mit einem eigenen Chunk; die
/// Nummern laufen über alle Dateien.  WHY eine Nummernfolge: Zähler-Nonce je Link eindeutig.
class LinkHead {
  LinkHead({
    required this.kind,
    required this.files,
    required this.chunkSize,
    required this.createdAt,
    required this.expiresAt,
  }) : chunks = _layout(kind, files, chunkSize) {
    if (!expiresAt.isAfter(createdAt)) {
      throw const FormatException('Ablauf liegt nicht nach der Erstellung');
    }
  }

  factory LinkHead.fromJson(Map<String, Object?> json) {
    if (readField<int>(json, 'v') != linkFormatVersion) {
      throw const FormatException('unbekannte Link-Version');
    }
    final LinkHead head = LinkHead(
      kind: readEnum(json, 'kind', LinkKind.values),
      files: readField<List<Object?>>(json, 'files').map((Object? f) {
        if (f is! Map<String, Object?>) {
          throw const FormatException('Datei-Eintrag ist kein Objekt');
        }
        return LinkFile.fromJson(f);
      }).toList(),
      chunkSize: readField<int>(json, 'chunkSize'),
      createdAt: readTime(json, 'createdAt'),
      expiresAt: readTime(json, 'expiresAt'),
    );
    if (readField<int>(json, 'chunkCount') != head.chunkCount) {
      throw const FormatException('chunkCount passt nicht zu den Größen');
    }
    return head;
  }

  final LinkKind kind;
  final List<LinkFile> files;
  final int chunkSize;
  final DateTime createdAt;
  final DateTime expiresAt;

  /// Alle Chunks in Nummernfolge.
  final List<LinkChunk> chunks;

  int get chunkCount => chunks.length;

  int get size => files.fold(0, (int sum, LinkFile f) => sum + f.size);

  /// Auch eine leere Datei hat einen (leeren) Chunk (wie PROTOCOL §3).
  static int chunkCountFor(int size, int chunkSize) =>
      size == 0 ? 1 : (size + chunkSize - 1) ~/ chunkSize;

  /// Prüft die Grenzen VOR dem Aufteilen.  WHY: sonst entstünden bei 200 × 4 GiB Millionen
  /// Einträge, bevor der Kopf abgelehnt wird.
  static List<LinkChunk> _layout(LinkKind kind, List<LinkFile> files, int chunkSize) {
    if (files.isEmpty || files.length > config.linkMaxFiles) {
      throw const FormatException('Zahl der Dateien außerhalb der Grenzen');
    }
    if (kind != LinkKind.file && files.length != 1) {
      throw const FormatException('ZIP und Text sind genau eine Datei');
    }
    if (files.fold(0, (int sum, LinkFile f) => sum + f.size) > config.linkMaxBytes) {
      throw const FormatException('Größe außerhalb der Grenzen');
    }
    if (chunkSize < config.linkMinChunkBytes || chunkSize > config.chunkBytes) {
      throw const FormatException('chunkSize außerhalb der Grenzen');
    }
    final List<LinkChunk> out = <LinkChunk>[];
    for (final (int file, LinkFile f) in files.indexed) {
      final int count = chunkCountFor(f.size, chunkSize);
      // WHY vorher festhalten: `generate` ist lazy, `out.length` wüchse beim Einfügen mit.
      final int first = out.length;
      out.addAll(
        Iterable<LinkChunk>.generate(count, (int i) {
          final int offset = i * chunkSize;
          return LinkChunk(
            index: first + i,
            file: file,
            offset: offset,
            length: i < count - 1 ? chunkSize : f.size - offset,
            isLastOfFile: i == count - 1,
          );
        }),
      );
    }
    return List<LinkChunk>.unmodifiable(out);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'v': linkFormatVersion,
    'kind': kind.name,
    'files': <Object?>[for (final LinkFile f in files) f.toJson()],
    'chunkSize': chunkSize,
    'chunkCount': chunkCount,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'expiresAt': expiresAt.millisecondsSinceEpoch,
  };
}

Uint8List _headAad(String linkId) => utf8Bytes('$linkFormatPrefix/head/$linkId');

Uint8List _chunkAad(String linkId, int index, {required bool isLast}) => concatBytes(<List<int>>[
  utf8Bytes('$linkFormatPrefix/chunk/$linkId'),
  u32be(index),
  <int>[if (isLast) 1 else 0],
]);

/// WHY Zähler: `data` gilt nur für diesen einen Link → jede Nonce kommt genau einmal vor.
Uint8List _chunkNonce(int index) => concatBytes(<List<int>>[Uint8List(8), u32be(index)]);

/// Wirft [FormatException], wenn der Kopf größer wird, als die Seite liest.
Future<Uint8List> sealLinkHead(LinkKeys keys, String linkId, LinkHead head) async {
  final Uint8List sealed = await sealJson(
    key: keys.head,
    aad: _headAad(checkId(linkId, 'linkId')),
    json: head.toJson(),
  );
  if (sealed.length > config.linkHeadMaxBytes) {
    throw const FormatException('Kopf zu groß (zu viele oder zu lange Namen)');
  }
  return sealed;
}

/// Wirft [CodecException] (Schlüssel/Daten passen nicht) oder [FormatException].
Future<LinkHead> openLinkHead(LinkKeys keys, String linkId, Uint8List sealed) async =>
    LinkHead.fromJson(await openJson(key: keys.head, aad: _headAad(linkId), sealed: sealed));

/// [isLast] = letzter Chunk seiner Datei.
Future<Uint8List> sealLinkChunk(
  LinkKeys keys,
  String linkId,
  int index, {
  required bool isLast,
  required List<int> plaintext,
}) => aeadSeal(
  key: keys.data,
  nonce: _chunkNonce(index),
  plaintext: plaintext,
  aad: _chunkAad(linkId, index, isLast: isLast),
);

/// Wirft [AeadException] bei falschem Schlüssel, vertauschtem oder abgeschnittenem Chunk.
Future<Uint8List> openLinkChunk(
  LinkKeys keys,
  String linkId,
  int index, {
  required bool isLast,
  required Uint8List sealed,
}) => aeadOpen(
  key: keys.data,
  sealed: sealed,
  aad: _chunkAad(linkId, index, isLast: isLast),
);

/// Pfade relativ zum Upload-Ordner (L1, L5).
abstract final class LinkPaths {
  static const String indexName = 'index.html';
  static const String sharesDir = 's';
  static const String headName = 'head.bin';
  static const String headTmpName = 'head.tmp';

  /// Leere Seite gegen Dateilisten (L5).
  static const String rootIndex = indexName;
  static const String sharesIndex = '$sharesDir/$indexName';

  static String linkDir(String linkId) => '$sharesDir/${checkId(linkId, 'linkId')}';

  static String page(String linkId) => '${linkDir(linkId)}/$indexName';

  static String head(String linkId) => '${linkDir(linkId)}/$headName';

  static String headTmp(String linkId) => '${linkDir(linkId)}/$headTmpName';

  /// Gleiches Namensschema wie die Gruppe (fünf Stellen).
  static String chunk(String linkId, int index) =>
      '${linkDir(linkId)}/${ServerPaths.chunkName(index)}';

  /// Testdatei der Einrichtungsprüfung (L2).
  static String probe(String probeId, String extension) =>
      'probe-${checkId(probeId, 'probeId')}.$extension';
}

/// Öffentliche Adresse eines Links ohne Schlüssel: `<base>s/<linkId>/`.
Uri linkPageUrl(Uri publicBase, String linkId) =>
    publicBase.resolve('${LinkPaths.linkDir(linkId)}/');

/// Der vollständige Link: Seite + `#` + Schlüssel (base64url ohne `=`).
/// WHY Fragment: der Browser schickt es nie an den Server (Kopf von PLAN_PUBLIC_LINKS).
String shareableLink(Uri pageUrl, Uint8List linkKey) =>
    '$pageUrl#${base64Url.encode(linkKey).replaceAll('=', '')}';

/// Prüft die vom Nutzer eingegebene öffentliche Adresse: nur `https`, ohne Query/Fragment/Login,
/// Pfad endet auf `/` (L12).  Wirft [FormatException].
Uri parsePublicBase(String text) {
  final Uri? uri = Uri.tryParse(text.trim());
  if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) {
    throw const FormatException('Adresse muss mit https:// beginnen');
  }
  if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) {
    throw const FormatException('Adresse ohne ?, # und Zugangsdaten angeben');
  }
  return uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');
}
