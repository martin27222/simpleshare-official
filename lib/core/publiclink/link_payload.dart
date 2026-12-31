// WHAT: Macht aus dem, was der Nutzer teilt, die Dateien für den Link (PLAN_PUBLIC_LINKS L14).
// WHY: hier entschieden: einzeln oder ZIP folgt allein aus der Auswahl, nicht aus dem Hochladen.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/filename.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/zip_writer.dart';

/// Was geteilt werden soll.
sealed class LinkContent {
  const LinkContent();
}

/// Eine Datei oder ein Ordner mit dem Namen, den der Empfänger sieht.
class LinkSource {
  const LinkSource({required this.path, required this.name, this.mime});

  final String path;
  final String name;

  /// Dateityp, falls bekannt; bei Ordnern ohne Bedeutung.
  final String? mime;
}

/// Dateien und/oder Ordner.  Nur Dateien → einzeln; mit Ordner oder sehr vielen → ein ZIP.
final class LinkFiles extends LinkContent {
  const LinkFiles(this.sources);

  final List<LinkSource> sources;
}

final class LinkText extends LinkContent {
  const LinkText(this.text);

  final String text;
}

/// Eine hochzuladende Datei und wie der Empfänger sie sieht.
class LinkPart {
  const LinkPart({required this.file, required this.meta});

  final File file;
  final LinkFile meta;
}

/// Was hochgeladen wird: eine oder mehrere Dateien ([LinkKind.file]) bzw. genau ein ZIP oder
/// Text.  [temporary]: nach dem Hochladen löschen (nur ZIP und Text, nie Dateien des Nutzers).
class LinkPayload {
  LinkPayload({required this.kind, required List<LinkPart> parts, required this.temporary})
    : parts = List<LinkPart>.unmodifiable(parts) {
    if (parts.isEmpty) {
      throw ArgumentError.value(parts, 'parts', 'leer');
    }
  }

  final LinkKind kind;
  final List<LinkPart> parts;
  final bool temporary;

  List<LinkFile> get files => <LinkFile>[for (final LinkPart x in parts) x.meta];

  /// Name für „Meine Links“ und Meldungen: die Datei bzw. „`<erste> +N`“.
  String get name =>
      parts.length == 1 ? parts.single.meta.name : '${parts.first.meta.name} +${parts.length - 1}';

  int get size => parts.fold(0, (int sum, LinkPart x) => sum + x.meta.size);

  Future<void> discard() async {
    if (!temporary) {
      return;
    }
    for (final LinkPart x in parts) {
      if (await x.file.exists()) {
        await x.file.delete();
      }
    }
  }
}

const String _textMime = 'text/plain; charset=utf-8';
const String _binaryMime = 'application/octet-stream';

/// Wirft [FileSystemException] (Quelle fehlt) oder [ZipTooLargeException] (über den Grenzen).
/// [workDir]: Ort für Zwischendateien (ZIP, Text).  [now]: nur für den Namen mehrerer Dateien.
Future<LinkPayload> prepareLinkPayload(LinkContent content, Directory workDir, DateTime now) =>
    switch (content) {
      LinkText(:final String text) => _textPayload(text, workDir),
      LinkFiles(:final List<LinkSource> sources) => _filesPayload(sources, workDir, now),
    };

/// Eine Zwischendatei als einziger Teil; über der Grenze → gelöscht + [ZipTooLargeException].
Future<LinkPayload> _single(File file, LinkKind kind, String name, String mime) async {
  final int size = await file.length();
  if (size > config.linkMaxBytes) {
    await file.delete();
    throw const ZipTooLargeException('größer als 4 GiB');
  }
  return LinkPayload(
    kind: kind,
    parts: <LinkPart>[
      LinkPart(
        file: file,
        meta: LinkFile(name: name, mime: mime, size: size),
      ),
    ],
    temporary: true,
  );
}

Future<LinkPayload> _textPayload(String text, Directory workDir) async {
  final File file = File(p.join(workDir.path, 'link-${randomId()}.txt'));
  await file.writeAsString(text, flush: true);
  return _single(file, LinkKind.text, 'text.txt', _textMime);
}

Future<LinkPayload> _filesPayload(List<LinkSource> sources, Directory workDir, DateTime now) async {
  if (sources.isEmpty) {
    throw ArgumentError.value(sources, 'sources', 'leer');
  }
  if (await _sendSeparately(sources)) {
    return _separatePayload(sources);
  }
  final List<ZipEntrySource> entries = await collectZipEntries(<ZipInput>[
    for (final LinkSource s in sources) ZipInput(path: s.path, name: s.name),
  ]);
  final File zip = File(p.join(workDir.path, 'link-${randomId()}.zip'));
  try {
    await writeZip(entries, zip);
  } on Object {
    if (await zip.exists()) {
      await zip.delete();
    }
    rethrow;
  }
  return _single(zip, LinkKind.zip, _zipName(sources, now), zipMime);
}

/// Nur Dateien (keine Ordner, keine Verknüpfungen) und nicht zu viele → einzeln (Plan L1).
/// WHY Ordner als ZIP: einzeln ginge die Ordnerstruktur verloren.
Future<bool> _sendSeparately(List<LinkSource> sources) async {
  if (sources.length > config.linkMaxFiles) {
    return false;
  }
  for (final LinkSource s in sources) {
    if (await FileSystemEntity.type(s.path, followLinks: false) != FileSystemEntityType.file) {
      return false;
    }
  }
  return true;
}

Future<LinkPayload> _separatePayload(List<LinkSource> sources) async {
  final Set<String> taken = <String>{};
  final List<(LinkSource, String, int)> sized = <(LinkSource, String, int)>[
    for (final LinkSource s in sources)
      (s, uniqueFileName(sanitizeFileName(s.name), taken), await File(s.path).length()),
  ];
  final int total = sized.fold(0, (int sum, (LinkSource, String, int) x) => sum + x.$3);
  if (total > config.linkMaxBytes) {
    throw const ZipTooLargeException('größer als 4 GiB');
  }
  return LinkPayload(
    kind: LinkKind.file,
    parts: <LinkPart>[
      for (final (LinkSource s, String name, int size) in sized)
        LinkPart(
          file: File(s.path),
          meta: LinkFile(name: name, mime: s.mime ?? _binaryMime, size: size),
        ),
    ],
    temporary: false,
  );
}

/// Ein Ordner → `<Ordner>.zip`; sonst `simpleshare-JJJJMMTT-HHMM.zip`.
String _zipName(List<LinkSource> sources, DateTime now) {
  if (sources.length == 1) {
    return '${sanitizeFileName(sources.single.name)}.zip';
  }
  return zipNameAt(now);
}
