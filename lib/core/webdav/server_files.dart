// WHAT: Schnittstelle zum Gruppen-Server: die sechs Datei-Aufrufe, die Sync und Einrichtung brauchen.
// WHY: Schnittstelle: ein Gerät ohne Konto nutzt einen lokalen Ordner als Server (Plan F_freunde E1), alles darüber läuft unverändert über denselben Codepfad.

import 'dart:typed_data';

import 'package:simpleshare/core/byte_listener.dart';

sealed class WebDavException implements Exception {
  const WebDavException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// Server nicht erreichbar oder Zeitüberschreitung.  Später erneut versuchen.
class WebDavNetworkException extends WebDavException {
  const WebDavNetworkException(super.message);
}

/// Benutzer oder App-Passwort falsch (401/403).
class WebDavAuthException extends WebDavException {
  const WebDavAuthException(super.message);
}

/// Unerwarteter Statuscode.
class WebDavStatusException extends WebDavException {
  const WebDavStatusException(this.status, String method, String path)
    : super('$method $path → $status');

  final int status;

  /// Serverseitige Störung (5xx) → der ganze Lauf sollte abbrechen.
  bool get isServerFault => status >= 500;
}

/// Antwort verletzt Format oder Größengrenze.
class WebDavProtocolException extends WebDavException {
  const WebDavProtocolException(super.message);
}

/// Ein Eintrag aus einer Ordnerliste.
class DavEntry {
  const DavEntry({
    required this.name,
    required this.isCollection,
    required this.size,
    required this.modified,
    required this.etag,
  });

  final String name;
  final bool isCollection;
  final int? size;
  final DateTime? modified;
  final String? etag;
}

/// Ergebnis von PROPFIND Depth 1.
class DavListing {
  const DavListing({required this.self, required this.children, required this.serverTime});

  /// Der Ordner selbst (fehlt, wenn der Server ihn nicht mitliefert).
  final DavEntry? self;
  final List<DavEntry> children;

  /// `Date`-Kopf der Antwort.  WHY: Alter wird gegen die Serveruhr gerechnet (PROTOCOL §5).
  final DateTime serverTime;
}

/// Datei-Aufrufe am Gruppen-Server.  Pfade sind relativ zum Gruppen-Ordner, mit `/` getrennt.
abstract interface class ServerFiles {
  /// Inhalt eines Ordners (eine Ebene).  `null`, wenn es ihn nicht gibt.
  Future<DavListing?> list(String dir);

  /// Dateiinhalt.  `null`, wenn es die Datei nicht gibt.  Bricht ab, wenn sie größer als
  /// [maxBytes] ist.  [onBytes] erfährt jedes empfangene Stück (Fortschritt).
  Future<Uint8List?> get(
    String path, {
    required int maxBytes,
    Duration? timeout,
    ByteListener onBytes = ignoreBytes,
  });

  /// Schreibt die Datei (überschreibt).  [onBytes] erfährt jedes gesendete Stück.
  Future<void> put(
    String path,
    Uint8List bytes, {
    Duration? timeout,
    ByteListener onBytes = ignoreBytes,
  });

  /// Legt die Datei nur an, wenn es sie noch nicht gibt.  `false` = gab es schon.
  Future<bool> putIfAbsent(String path, Uint8List bytes);

  /// Benennt eine Datei um und überschreibt ein vorhandenes Ziel.
  Future<void> move(String from, String to);

  /// Löscht eine Datei.  Fehlt sie schon, gilt das als Erfolg.
  Future<void> deleteFile(String path);

  /// Löscht einen Ordner samt Inhalt.  Fehlt er schon, gilt das als Erfolg.
  Future<void> deleteDir(String dir);

  /// Legt einen Ordner an.  `false` = gab es schon.
  Future<bool> mkcol(String dir);

  void close();
}
