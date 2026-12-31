// WHAT: Gruppen-Server als lokaler Ordner für ein Gerät ohne Konto (Plan F_freunde E1); verhält sich wie WebDAV (404 → null, fehlender Elternordner → 409).
// WHY: Sync, Verlauf und Direktweg laufen damit unverändert; das Gerät ist eine Gruppe aus einem Gerät.
// Datei-Zeiten und `serverTime` kommen von [clock], Ordner-Zeiten vom Dateisystem (im Betrieb dieselbe Uhr).

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/webdav/server_files.dart';

class LocalServerFiles implements ServerFiles {
  /// WHY normalisiert: aus `Uri.directory` kommt ein Pfad mit `/` am Ende; Vergleiche mit
  /// `p.dirname` brauchen die kanonische Form.
  LocalServerFiles(Directory dir, {this.clock = systemClock})
    : root = Directory(p.normalize(dir.absolute.path));

  /// Ordner, der den Gruppen-Ordner auf dem Server vertritt.
  final Directory root;
  final Clock clock;

  /// Zwischendateien liegen neben [root], nie darin.  WHY: eine halb geschriebene Datei darf in
  /// keiner Ordnerliste auftauchen; `rename` im selben Dateisystem macht das Schreiben atomar.
  Directory get _tmp => Directory('${root.path}.tmp');

  /// Pfad unterhalb von [root].  WHY streng: Pfade kommen zwar nur aus eigenem Code, ein Fehler
  /// dort darf aber nie außerhalb des Ordners schreiben oder löschen.
  String _resolve(String path) {
    final List<String> parts = path.split('/').where((String s) => s.isNotEmpty).toList();
    for (final String part in parts) {
      if (part == '.' || part == '..' || part.contains(r'\') || part.contains('\x00')) {
        throw ArgumentError.value(path, 'path', 'unzulässiger Pfad');
      }
    }
    return p.joinAll(<String>[root.path, ...parts]);
  }

  /// Fehler des Dateisystems wie eine Netzstörung behandeln: der Lauf versucht es später neu.
  Future<T> _io<T>(String method, Future<T> Function() work) async {
    try {
      return await work();
    } on FileSystemException catch (e) {
      throw WebDavNetworkException('Lokal $method: ${e.osError?.errorCode ?? '-'}');
    }
  }

  Future<void> _requireParent(String target, String method, String path) async {
    final String parent = p.dirname(target);
    if (parent == root.path) {
      // WHY: der Gruppen-Ordner selbst gibt es auf einem WebDAV-Server immer.
      await root.create(recursive: true);
      return;
    }
    if (!await Directory(parent).exists()) {
      throw WebDavStatusException(409, method, path);
    }
  }

  Future<DavEntry?> _entry(FileSystemEntity entity) async {
    final FileStat stat = await entity.stat();
    if (stat.type == FileSystemEntityType.notFound) {
      return null;
    }
    final bool isDir = stat.type == FileSystemEntityType.directory;
    return DavEntry(
      name: p.basename(entity.path),
      isCollection: isDir,
      size: isDir ? null : stat.size,
      modified: stat.modified.toUtc(),
      etag: isDir ? null : '${stat.modified.microsecondsSinceEpoch}-${stat.size}',
    );
  }

  @override
  Future<DavListing?> list(String dir) => _io('LIST', () async {
    final Directory target = Directory(_resolve(dir));
    if (!await target.exists()) {
      return null;
    }
    final List<DavEntry> children = <DavEntry>[];
    await for (final FileSystemEntity child in target.list(followLinks: false)) {
      final DavEntry? entry = await _entry(child);
      // WHY: zwischen Liste und `stat` kann ein paralleler Lauf löschen (Abbrechen).
      if (entry != null) {
        children.add(entry);
      }
    }
    return DavListing(self: await _entry(target), children: children, serverTime: clock());
  });

  @override
  Future<Uint8List?> get(
    String path, {
    required int maxBytes,
    Duration? timeout,
    ByteListener onBytes = ignoreBytes,
  }) => _io('GET', () async {
    final File file = File(_resolve(path));
    if (!await file.exists()) {
      return null;
    }
    if (await file.length() > maxBytes) {
      throw WebDavProtocolException('Antwort auf GET größer als $maxBytes Bytes');
    }
    final Uint8List bytes = await file.readAsBytes();
    onBytes(bytes.length);
    return bytes;
  });

  @override
  Future<void> put(
    String path,
    Uint8List bytes, {
    Duration? timeout,
    ByteListener onBytes = ignoreBytes,
  }) => _io('PUT', () async {
    final String target = _resolve(path);
    await _requireParent(target, 'PUT', path);
    await _writeAtomic(target, bytes);
    onBytes(bytes.length);
  });

  @override
  Future<bool> putIfAbsent(String path, Uint8List bytes) => _io('PUT', () async {
    final String target = _resolve(path);
    await _requireParent(target, 'PUT', path);
    // WHY Sperre je Ordner: Dart kennt kein „umbenennen, nur wenn das Ziel fehlt"; alle Zugriffe
    // eines Geräts laufen in einer Dart-Instanz (README_plattform.md: `EngineHolder`).
    return _exclusive(root.path, () async {
      if (await FileSystemEntity.type(target, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return false;
      }
      await _writeAtomic(target, bytes);
      return true;
    });
  });

  @override
  Future<void> move(String from, String to) => _io('MOVE', () async {
    final File source = File(_resolve(from));
    if (!await source.exists()) {
      throw WebDavStatusException(404, 'MOVE', from);
    }
    final String target = _resolve(to);
    await _requireParent(target, 'MOVE', from);
    await source.rename(target);
  });

  @override
  Future<void> deleteFile(String path) => _io('DELETE', () async {
    final String target = _resolve(path);
    switch (await FileSystemEntity.type(target, followLinks: false)) {
      case FileSystemEntityType.notFound:
        return;
      case FileSystemEntityType.file:
        await File(target).delete();
      case FileSystemEntityType.directory:
      case FileSystemEntityType.link:
      case FileSystemEntityType.pipe:
      case FileSystemEntityType.unixDomainSock:
        // WHY werfen: kein Aufrufer löscht einen Ordner als Datei; leise nichts tun hieße Fehler
        // verdecken (Constitution: kein stiller Fallback).
        throw WebDavStatusException(409, 'DELETE', path);
    }
  });

  @override
  Future<void> deleteDir(String dir) => _io('DELETE', () async {
    final String target = _resolve(dir);
    switch (await FileSystemEntity.type(target, followLinks: false)) {
      case FileSystemEntityType.notFound:
        return;
      case FileSystemEntityType.directory:
        await Directory(target).delete(recursive: true);
      case FileSystemEntityType.file:
      case FileSystemEntityType.link:
      case FileSystemEntityType.pipe:
      case FileSystemEntityType.unixDomainSock:
        throw WebDavStatusException(409, 'DELETE', dir);
    }
  });

  @override
  Future<bool> mkcol(String dir) => _io('MKCOL', () async {
    final String target = _resolve(dir);
    if (await FileSystemEntity.type(target) != FileSystemEntityType.notFound) {
      return false;
    }
    if (target == root.path) {
      await root.create(recursive: true);
      return true;
    }
    await _requireParent(target, 'MKCOL', dir);
    await Directory(target).create();
    return true;
  });

  @override
  void close() {}

  /// Zwischendateien eines abgebrochenen Laufs löschen.  Nur beim Öffnen rufen: es gibt je Gerät
  /// eine Dart-Instanz (README_plattform.md: `EngineHolder`), also schreibt dann niemand.
  Future<void> sweepStaging() => _io('SWEEP', () async {
    if (await _tmp.exists()) {
      await _tmp.delete(recursive: true);
    }
  });

  static final Map<String, Future<void>> _tails = <String, Future<void>>{};

  static Future<T> _exclusive<T>(String key, Future<T> Function() work) {
    final Future<T> run = (_tails[key] ?? Future<void>.value()).then((_) => work());
    _tails[key] = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<File> _stage(Uint8List bytes) async {
    await _tmp.create(recursive: true);
    final File staged = File(p.join(_tmp.path, randomId()));
    await staged.writeAsBytes(bytes, flush: true);
    await staged.setLastModified(clock());
    return staged;
  }

  Future<void> _writeAtomic(String target, Uint8List bytes) async {
    final File staged = await _stage(bytes);
    try {
      await staged.rename(target);
    } on FileSystemException {
      await staged.delete();
      rethrow;
    }
  }
}
