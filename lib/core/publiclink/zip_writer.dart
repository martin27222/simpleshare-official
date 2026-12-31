// WHAT: Schreibt mehrere Dateien/Ordner als EIN ZIP (PLAN_PUBLIC_LINKS L14).
// WHY: selbst gebaut: nur Schreiben, nur zwei Verfahren (speichern, Deflate) → ~150 Zeilen statt eines Pakets; ZIP öffnet überall ohne Zusatz-App.  Ohne ZIP64 → Grenzen in config.dart.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/filename.dart';

/// Zu groß für ein ZIP ohne ZIP64 (4 GiB, 65535 Einträge).
class ZipTooLargeException implements Exception {
  const ZipTooLargeException(this.message);

  final String message;

  @override
  String toString() => 'ZipTooLargeException: $message';
}

/// Schon komprimierte Formate werden nur eingepackt.
/// WHY: erneutes Deflate kostet Zeit und spart fast nichts.
const Set<String> _storedExtensions = <String>{
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'avif', //
  'mp4', 'mov', 'm4v', 'mkv', 'webm', 'avi', //
  'mp3', 'm4a', 'aac', 'ogg', 'opus', 'flac', //
  'zip', '7z', 'rar', 'gz', 'tgz', 'bz2', 'xz', 'zst', //
  'pdf', 'docx', 'xlsx', 'pptx', 'odt', 'ods', 'odp', 'epub', 'apk', 'jar', 'dmg',
};

bool shouldStore(String name) {
  final String ext = p.extension(name).toLowerCase();
  return ext.length > 1 && _storedExtensions.contains(ext.substring(1));
}

/// Ein Eintrag im ZIP: [zipPath] mit `/`, ohne führendes `/`.  [source] `null` = Ordner.
class ZipEntrySource {
  const ZipEntrySource({required this.zipPath, required this.source});

  final String zipPath;
  final File? source;
}

const String zipMime = 'application/zip';

/// Name eines ZIP aus mehreren Quellen: `simpleshare-JJJJMMTT-HHMM.zip` (Ortszeit von [now]).
/// WHY hier: Link (L14) und „Als ZIP senden“ (D43) benennen gleich.
String zipNameAt(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final DateTime t = now.toLocal();
  return 'simpleshare-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}.zip';
}

/// Eine Quelle (Datei oder Ordner) und der Name, unter dem sie im ZIP oben steht.
class ZipInput {
  const ZipInput({required this.path, required this.name});

  final String path;
  final String name;
}

/// Sammelt Einträge aus Dateien und Ordnern.  Ordner rekursiv unter ihrem Namen.
/// Gleiche Namen oben bekommen „ (2)", „ (3)" …  Namen: nur der letzte Pfadteil.
/// Verknüpfungen (Symlinks) werden übersprungen.  WHY: ein Link im Ordner darf keine Datei
/// von außerhalb mitschicken.
Future<List<ZipEntrySource>> collectZipEntries(List<ZipInput> inputs) async {
  final List<ZipEntrySource> entries = <ZipEntrySource>[];
  final Set<String> used = <String>{};
  void add(String zipPath, File? source) {
    if (!used.add(zipPath)) {
      throw FileSystemException('Name doppelt im ZIP', zipPath);
    }
    entries.add(ZipEntrySource(zipPath: zipPath, source: source));
  }

  final Set<String> topNames = <String>{};
  for (final ZipInput input in inputs) {
    final FileSystemEntityType type = await FileSystemEntity.type(input.path, followLinks: false);
    final String base = uniqueFileName(sanitizeFileName(input.name), topNames);
    switch (type) {
      case FileSystemEntityType.file:
        add(base, File(input.path));
      case FileSystemEntityType.directory:
        add('$base/', null);
        final List<FileSystemEntity> children = await Directory(input.path)
            .list(recursive: true, followLinks: false)
            .toList();
        children.sort((FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path));
        for (final FileSystemEntity child in children) {
          // WHY jeder Teil bereinigt: Namen aus fremden Ordnern (Archiv, Repo) dürfen beim
          // Empfänger weder aus dem Zielordner zeigen („..\\") noch Endungen tarnen (Bidi).
          final String rel = p
              .split(p.relative(child.path, from: input.path))
              .map(sanitizeFileName)
              .join('/');
          // WHY Typ neu lesen: `list` meldet auch Pipes/Geräte als File; Lesen hinge dann.
          final FileSystemEntityType childType = await FileSystemEntity.type(
            child.path,
            followLinks: false,
          );
          if (childType == FileSystemEntityType.file) {
            add('$base/$rel', File(child.path));
          } else if (childType == FileSystemEntityType.directory) {
            add('$base/$rel/', null);
          }
        }
      case FileSystemEntityType.link:
      case FileSystemEntityType.notFound:
      case FileSystemEntityType.pipe:
      case FileSystemEntityType.unixDomainSock:
        throw FileSystemException('Keine Datei und kein Ordner', input.path);
    }
  }
  if (entries.length > config.linkMaxZipEntries) {
    throw const ZipTooLargeException('zu viele Dateien');
  }
  return entries;
}

/// Schreibt [entries] nach [target].  Gibt die Größe des ZIPs zurück.
Future<int> writeZip(List<ZipEntrySource> entries, File target) async {
  final RandomAccessFile out = await target.open(mode: FileMode.writeOnly);
  try {
    final List<_Central> central = <_Central>[];
    for (final ZipEntrySource entry in entries) {
      central.add(await _writeEntry(out, entry));
    }
    final int cdStart = await out.position();
    for (final _Central c in central) {
      await out.writeFrom(c.header());
    }
    final int cdSize = await out.position() - cdStart;
    _checkOffset(cdStart + cdSize + 22);
    final _Le eocd = _Le()
      ..u32(0x06054b50)
      ..u16(0)
      ..u16(0)
      ..u16(central.length)
      ..u16(central.length)
      ..u32(cdSize)
      ..u32(cdStart)
      ..u16(0);
    await out.writeFrom(eocd.bytes());
    return await out.position();
  } finally {
    await out.close();
  }
}

void _checkOffset(int value) {
  if (value > config.linkMaxBytes) {
    throw const ZipTooLargeException('ZIP würde größer als 4 GiB');
  }
}

Future<_Central> _writeEntry(RandomAccessFile out, ZipEntrySource entry) async {
  final Uint8List name = Uint8List.fromList(utf8.encode(entry.zipPath));
  final File? source = entry.source;
  final DateTime modified = source == null ? DateTime.now() : await source.lastModified();
  final int offset = await out.position();
  final bool deflate = source != null && !shouldStore(entry.zipPath);
  // Bit 11: Namen in UTF-8.  Bit 3: Prüfsumme und Größen folgen hinter den Daten (nur Deflate).
  // WHY Bit 3 nur bei Deflate: gespeicherte Einträge mit Bit 3 lesen manche Programme falsch.
  final int flags = 0x0800 | (deflate ? 0x0008 : 0);
  final int method = deflate ? 8 : 0;

  int crc = 0;
  int size = 0;
  if (source != null && !deflate) {
    final ({int crc, int size}) pre = await _crcOf(source);
    crc = pre.crc;
    size = pre.size;
  }
  final _Le local = _Le()
    ..u32(0x04034b50)
    ..u16(20)
    ..u16(flags)
    ..u16(method)
    ..dosTime(modified)
    ..u32(crc)
    ..u32(size)
    ..u32(size)
    ..u16(name.length)
    ..u16(0)
    ..raw(name);
  await out.writeFrom(local.bytes());

  int compressed = size;
  if (source != null && deflate) {
    final _DeflateResult r = await _deflateInto(out, source);
    crc = r.crc;
    size = r.size;
    compressed = r.compressed;
    final _Le descriptor = _Le()
      ..u32(0x08074b50)
      ..u32(crc)
      ..u32(compressed)
      ..u32(size);
    await out.writeFrom(descriptor.bytes());
  } else if (source != null) {
    final int copied = await _copyInto(out, source, expectedCrc: crc);
    if (copied != size) {
      throw FileSystemException('Datei hat sich beim Packen geändert', source.path);
    }
  }
  _checkOffset(await out.position());
  return _Central(
    name: name,
    flags: flags,
    method: method,
    modified: modified,
    crc: crc,
    compressed: compressed,
    size: size,
    offset: offset,
    isDir: source == null,
  );
}

Future<({int crc, int size})> _crcOf(File source) async {
  final _Crc32 crc = _Crc32();
  int size = 0;
  await for (final List<int> block in source.openRead()) {
    crc.add(block);
    size += block.length;
    _checkOffset(size);
  }
  return (crc: crc.value, size: size);
}

/// Kopiert und prüft dabei die Prüfsumme erneut.
/// WHY: ändert sich die Datei zwischen den zwei Durchgängen, wäre das ZIP sonst kaputt.
Future<int> _copyInto(RandomAccessFile out, File source, {required int expectedCrc}) async {
  final _Crc32 crc = _Crc32();
  int size = 0;
  await for (final List<int> block in source.openRead()) {
    crc.add(block);
    size += block.length;
    _checkOffset(size);
    await out.writeFrom(block);
  }
  if (crc.value != expectedCrc) {
    throw FileSystemException('Datei hat sich beim Packen geändert', source.path);
  }
  return size;
}

class _DeflateResult {
  const _DeflateResult(this.crc, this.size, this.compressed);

  final int crc;
  final int size;
  final int compressed;
}

Future<_DeflateResult> _deflateInto(RandomAccessFile out, File source) async {
  final _Crc32 crc = _Crc32();
  int size = 0;
  int compressed = 0;
  final Stream<List<int>> deflated = source
      .openRead()
      .map((List<int> block) {
        crc.add(block);
        size += block.length;
        _checkOffset(size);
        return block;
      })
      .transform(ZLibEncoder(raw: true, level: 6));
  await for (final List<int> block in deflated) {
    compressed += block.length;
    _checkOffset(compressed);
    await out.writeFrom(block);
  }
  return _DeflateResult(crc.value, size, compressed);
}

class _Central {
  const _Central({
    required this.name,
    required this.flags,
    required this.method,
    required this.modified,
    required this.crc,
    required this.compressed,
    required this.size,
    required this.offset,
    required this.isDir,
  });

  final Uint8List name;
  final int flags;
  final int method;
  final DateTime modified;
  final int crc;
  final int compressed;
  final int size;
  final int offset;
  final bool isDir;

  Uint8List header() =>
      (_Le()
            ..u32(0x02014b50)
            // Erstellt unter Unix (3), Version 2.0.  WHY Unix: Rechte unten werden dann gelesen.
            ..u16(0x0314)
            ..u16(20)
            ..u16(flags)
            ..u16(method)
            ..dosTime(modified)
            ..u32(crc)
            ..u32(compressed)
            ..u32(size)
            ..u16(name.length)
            ..u16(0)
            ..u16(0)
            ..u16(0)
            ..u16(0)
            // Rechte: Ordner 0755, Datei 0644 (nie ausführbar); MS-DOS-Ordnerbit für Windows.
            ..u32(isDir ? (0x41ED << 16) | 0x10 : 0x81A4 << 16)
            ..u32(offset)
            ..raw(name))
          .bytes();
}

/// Little-Endian-Puffer für ZIP-Strukturen.
class _Le {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void u16(int v) => _b.add(<int>[v & 0xFF, (v >> 8) & 0xFF]);

  void u32(int v) => _b.add(<int>[v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

  void raw(List<int> bytes) => _b.add(bytes);

  /// MS-DOS-Zeit (2-s-Auflösung, ab 1980).  Ältere Zeiten → 1980-01-01.
  void dosTime(DateTime t) {
    final DateTime local = t.toLocal();
    final bool valid = local.year >= 1980 && local.year <= 2107;
    final int year = valid ? local.year : 1980;
    final int month = valid ? local.month : 1;
    final int day = valid ? local.day : 1;
    final int time = valid ? (local.hour << 11) | (local.minute << 5) | (local.second ~/ 2) : 0;
    u16(time);
    u16(((year - 1980) << 9) | (month << 5) | day);
  }

  Uint8List bytes() => _b.takeBytes();
}

/// CRC-32 (IEEE, wie ZIP).
class _Crc32 {
  static final Uint32List _table = Uint32List.fromList(
    List<int>.generate(256, (int n) {
      int c = n;
      for (int k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      return c;
    }),
  );

  int _crc = 0xFFFFFFFF;

  void add(List<int> data) {
    int c = _crc;
    for (final int byte in data) {
      c = _table[(c ^ byte) & 0xFF] ^ (c >> 8);
    }
    _crc = c;
  }

  int get value => _crc ^ 0xFFFFFFFF;
}
