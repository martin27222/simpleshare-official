// WHAT: Link hochladen, auflisten, widerrufen, täglich pflegen (PLAN_PUBLIC_LINKS L2, L6b, L7, L8, L16).
// WHY: ein Modul: alle Zugriffe auf Upload-Ordner und „Meine Links" laufen hier; die App ruft nur diese wenigen Funktionen.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:http/http.dart' as http;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/link_payload.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/core/webdav/client.dart';

/// Ergebnis der Einrichtungsprüfung (L2).
enum LinkProbe {
  ok,

  /// Upload-Ordner fehlt oder lässt sich nicht beschreiben.
  uploadFailed,

  /// Öffentliche Adresse antwortet, liefert die Testdatei aber nicht (falsche Adresse, Website
  /// fehlt).
  notPublic,

  /// Öffentliche Adresse antwortet gar nicht (Netz, DNS, Zertifikat, Zeitüberschreitung).
  unreachable,

  /// Öffentliche Adresse liefert andere Bytes (Anbieter verändert Dateien, L-R3).
  altered,
}

/// Der Link liegt unter einer anderen öffentlichen Adresse als der dieses Geräts; hier lassen
/// sich seine Daten nicht löschen (Prüfung M2: sonst verschwände nur der Eintrag).
class LinkElsewhereException implements Exception {
  const LinkElsewhereException(this.linkId);

  final String linkId;

  @override
  String toString() => 'LinkElsewhereException: $linkId';
}

/// Ergebnis der täglichen Pflege.
class LinkMaintenance {
  const LinkMaintenance({required this.expired, required this.tampered, required this.orphans});

  final int expired;

  /// Links, deren Entschlüsselungsseite auf dem Server nicht mehr der eigenen glich → widerrufen.
  final List<LinkRecord> tampered;
  final int orphans;
}

/// Wer der Ersteller ist und womit „Meine Links" verschlüsselt/signiert wird.
class LinkOwner {
  const LinkOwner({required this.deviceId, required this.metaKey, required this.signer});

  final String deviceId;
  final Uint8List metaKey;
  final DeviceKeyPair signer;
}

class LinkPublisher {
  LinkPublisher({
    required WebDavClient upload,
    required ServerFiles group,
    required Uri publicBase,
    required LinkOwner owner,
    required Uint8List page,
    required Uint8List? Function(String deviceId) publicKeyOf,
    http.Client? publicHttp,
    this._probeRetryDelays = config.linkProbeRetryDelays,
  }) : _uploadDav = upload,
       _groupDav = group,
       _publicBase = publicBase,
       _ownerKeys = owner,
       _pageBytes = page,
       _trustedKey = publicKeyOf,
       _http = publicHttp ?? http.Client() {
    if (!publicBase.isScheme('https') || !publicBase.path.endsWith('/')) {
      // WHY: WebCrypto läuft nur über HTTPS (L12); Pfade werden relativ aufgelöst.
      throw ArgumentError.value(publicBase.toString(), 'publicBase', 'https und / am Ende');
    }
  }

  final WebDavClient _uploadDav;
  final ServerFiles _groupDav;
  final Uri _publicBase;
  final LinkOwner _ownerKeys;
  final Uint8List _pageBytes;
  final Uint8List? Function(String deviceId) _trustedKey;
  final http.Client _http;

  /// WHY überschreibbar: Tests laufen ohne echte Wartezeit.
  final List<Duration> _probeRetryDelays;

  /// SHA-256 der Seite dieser App-Version; kommt in jeden neuen Eintrag.
  late final Uint8List _pageSha256 = Uint8List.fromList(hash.sha256.convert(_pageBytes).bytes);

  static const String _tag = 'link';

  static final Uint8List _blankPage = utf8Bytes('<!doctype html><title></title>');

  void close() => _http.close();

  // --- Einrichtung (L2) ---

  /// Testdateien hochladen, öffentlich lesen, vergleichen, löschen.
  /// WHY zwei Dateien: Zufallsbytes prüfen, dass Binärdaten unverändert ankommen (L-R3); die
  /// echte Seite als `.html` prüft, dass der Anbieter HTML nicht umschreibt (sonst hielte die
  /// Pflege jede Seite für verändert und widerriefe alle Links).
  Future<LinkProbe> probe() async {
    final String probeId = randomId();
    for (final (String extension, Uint8List bytes) in <(String, Uint8List)>[
      ('bin', randomBytes(64)),
      ('html', _pageBytes),
    ]) {
      final LinkProbe result = await _probeOne(LinkPaths.probe(probeId, extension), bytes);
      if (result != LinkProbe.ok) {
        return result;
      }
    }
    return LinkProbe.ok;
  }

  Future<LinkProbe> _probeOne(String path, Uint8List bytes) async {
    try {
      await _uploadDav.put(path, bytes);
    } on WebDavException catch (e) {
      Log.d(_tag, 'Link-Prüfung: Upload scheitert: $e');
      return LinkProbe.uploadFailed;
    }
    try {
      return await _probeServed(_publicBase.resolve(path), bytes);
    } finally {
      await _ignoreFailure(() => _uploadDav.deleteFile(path));
    }
  }

  /// Öffentlich lesen und vergleichen; bei fehlender Datei oder Antwort nach Pausen erneut.
  /// WHY `altered` nie wiederholen: veränderte Bytes sind kein Aussetzer, sondern der Anbieter.
  Future<LinkProbe> _probeServed(Uri uri, Uint8List bytes) async {
    LinkProbe result = await _probeFetch(uri, bytes);
    for (final Duration pause in _probeRetryDelays) {
      if (result == LinkProbe.ok || result == LinkProbe.altered) {
        break;
      }
      Log.d(_tag, 'Link-Prüfung: $result, neuer Versuch in $pause');
      await Future<void>.delayed(pause);
      result = await _probeFetch(uri, bytes);
    }
    return result;
  }

  Future<LinkProbe> _probeFetch(Uri uri, Uint8List bytes) async =>
      switch (await _fetchPublicResult(uri, bytes.length + 1)) {
        _Served(:final Uint8List body) =>
          constantTimeEquals(body, bytes) ? LinkProbe.ok : LinkProbe.altered,
        _NotServed() => LinkProbe.notPublic,
        _NoAnswer() => LinkProbe.unreachable,
      };

  // --- Veröffentlichen (L16) ---

  /// Lädt [payload] hoch und legt den Eintrag in „Meine Links" an.
  /// Bricht etwas ab, wird der halbe Link gelöscht (sonst räumt die Pflege nach 24 h auf).
  Future<LinkRecord> publish(
    LinkPayload payload, {
    required int ttlDays,
    void Function(int doneChunks, int totalChunks)? progress,
  }) async {
    if (!config.linkTtlDays.contains(ttlDays)) {
      throw ArgumentError.value(ttlDays, 'ttlDays', 'nicht wählbar');
    }
    final DavListing? root = await _uploadDav.list('');
    if (root == null) {
      throw const WebDavStatusException(404, 'PROPFIND', 'Upload-Ordner');
    }
    // WHY Serverzeit: Ablauf und Aufräumen rechnen mit der Uhr des Servers (PROTOCOL §5).
    final DateTime createdAt = root.serverTime;
    final String linkId = randomId();
    final Uint8List linkKey = randomBytes(aeadKeyBytes);
    final LinkKeys keys = await LinkKeys.derive(linkKey);
    final LinkHead head = LinkHead(
      kind: payload.kind,
      files: payload.files,
      chunkSize: config.chunkBytes,
      createdAt: createdAt,
      expiresAt: createdAt.add(Duration(days: ttlDays)),
    );
    final LinkRecord record = LinkRecord(
      linkId: linkId,
      key: linkKey,
      pageUrl: linkPageUrl(_publicBase, linkId),
      name: payload.name,
      kind: payload.kind,
      size: payload.size,
      createdAt: head.createdAt,
      expiresAt: head.expiresAt,
      creator: _ownerKeys.deviceId,
      pageSha256: _pageSha256,
    );
    try {
      // WHY Marke zuerst: bricht alles ab, findet die Pflege den halben Ordner über die Marke.
      await _groupDav.mkcol(ServerPaths.linksDir);
      await _groupDav.put(ServerPaths.linkPendingFile(linkId), Uint8List(0));
      await _ensureShareDirs();
      await _uploadDav.mkcol(LinkPaths.linkDir(linkId));
      await _uploadDav.put(LinkPaths.page(linkId), _pageBytes);
      // WHY vor den Chunks: ein zu großer Kopf soll nicht erst nach dem ganzen Upload auffallen.
      final Uint8List sealedHead = await sealLinkHead(keys, linkId, head);
      await _uploadChunks(payload, head, keys, linkId, progress);
      await _uploadDav.put(LinkPaths.headTmp(linkId), sealedHead);
      await _uploadDav.move(LinkPaths.headTmp(linkId), LinkPaths.head(linkId));
      await _writeRecord(record);
    } on Object {
      await _ignoreFailure(() => _uploadDav.deleteDir(LinkPaths.linkDir(linkId)));
      await _ignoreFailure(() => _groupDav.deleteFile(ServerPaths.linkPendingFile(linkId)));
      rethrow;
    }
    // WHY Fehler egal: eine Marke neben einem Eintrag lässt die Pflege nur stehen bzw. entfernen.
    await _ignoreFailure(() => _groupDav.deleteFile(ServerPaths.linkPendingFile(linkId)));
    return record;
  }

  Future<void> _ensureShareDirs() async {
    await _uploadDav.mkcol(LinkPaths.sharesDir);
    // WHY leere Seiten: falls „Ordnerinhalt auflisten" je aktiviert wird, zeigt der Server
    // trotzdem keine Liste der Links (L5).
    await _uploadDav.putIfAbsent(LinkPaths.rootIndex, _blankPage);
    await _uploadDav.putIfAbsent(LinkPaths.sharesIndex, _blankPage);
  }

  /// Chunks in Nummernfolge über alle Dateien ([LinkHead.chunks]).
  Future<void> _uploadChunks(
    LinkPayload payload,
    LinkHead head,
    LinkKeys keys,
    String linkId,
    void Function(int, int)? progress,
  ) async {
    RandomAccessFile? open;
    try {
      for (final LinkChunk c in head.chunks) {
        if (c.offset == 0) {
          await open?.close();
          open = await _openPart(payload.parts[c.file]);
        }
        final RandomAccessFile file = open ?? (throw StateError('Datei nicht geöffnet'));
        final Uint8List plain = await file.read(c.length);
        if (plain.length != c.length) {
          throw FileSystemException('Datei kürzer als erwartet', file.path);
        }
        // WHY: gewachsene Datei → Empfänger bekäme einen gemischten Stand.  Gleich lang, aber
        // geändert, fällt hier nicht auf (bewusst offen: bräuchte eine Prüfsumme vorab).
        if (c.isLastOfFile && await file.position() != await file.length()) {
          throw FileSystemException('Datei hat sich geändert', file.path);
        }
        final Uint8List sealed = await sealLinkChunk(
          keys,
          linkId,
          c.index,
          isLast: c.isLastOfFile,
          plaintext: plain,
        );
        await _uploadDav.put(
          LinkPaths.chunk(linkId, c.index),
          sealed,
          timeout: config.chunkRequestTimeout,
        );
        progress?.call(c.index + 1, head.chunkCount);
      }
    } finally {
      await open?.close();
    }
  }

  /// WHY Länge prüfen: der Kopf nennt die Größe von der Auswahl; geändert → Empfänger bekäme
  /// abgeschnittene oder falsch zusammengesetzte Daten.
  static Future<RandomAccessFile> _openPart(LinkPart part) async {
    final RandomAccessFile file = await part.file.open();
    if (await file.length() != part.meta.size) {
      await file.close();
      throw FileSystemException('Datei hat sich geändert', part.file.path);
    }
    return file;
  }

  // --- Meine Links (L8) ---

  Future<void> _writeRecord(LinkRecord record) async {
    await _groupDav.put(
      ServerPaths.linkRecordFile(record.linkId),
      await sealLinkRecord(metaKey: _ownerKeys.metaKey, record: record, signer: _ownerKeys.signer),
    );
  }

  /// Alle lesbaren Einträge, neueste zuerst.  Fremde oder kaputte Einträge werden übergangen.
  Future<List<LinkRecord>> records() async => (await _readRecords()).records;

  Future<({List<LinkRecord> records, DateTime serverTime})> _readRecords() async {
    final DavListing? listing = await _groupDav.list(ServerPaths.linksDir);
    if (listing == null) {
      return (records: <LinkRecord>[], serverTime: DateTime.now().toUtc());
    }
    final List<LinkRecord> records = <LinkRecord>[];
    for (final DavEntry entry in listing.children) {
      final String? linkId = ServerPaths.linkIdOf(entry.name);
      if (entry.isCollection || linkId == null) {
        continue;
      }
      final LinkRecord? record = await _readRecord(linkId);
      if (record != null) {
        records.add(record);
      }
    }
    records.sort((LinkRecord a, LinkRecord b) => b.createdAt.compareTo(a.createdAt));
    return (records: records, serverTime: listing.serverTime);
  }

  Future<LinkRecord?> _readRecord(String linkId) async {
    final Uint8List? sealed = await _groupDav.get(
      ServerPaths.linkRecordFile(linkId),
      maxBytes: config.maxMetaBytes,
    );
    if (sealed == null) {
      return null;
    }
    try {
      final LinkRecord? record = await openLinkRecord(
        metaKey: _ownerKeys.metaKey,
        linkId: linkId,
        sealed: sealed,
        publicKeyOf: _trustedKey,
      );
      if (record == null) {
        Log.d(_tag, 'Link-Eintrag $linkId: nicht von einem vertrauten Gerät – übergangen');
      }
      return record;
    } on CodecException catch (e) {
      Log.d(_tag, 'Link-Eintrag $linkId unlesbar: $e');
      return null;
    } on FormatException catch (e) {
      Log.d(_tag, 'Link-Eintrag $linkId fehlerhaft: $e');
      return null;
    }
  }

  /// Liegt [record] unter der öffentlichen Adresse dieses Geräts?  Nur dann erreicht dieses Gerät
  /// seine Daten (Einstellungen gelten je Gerät).
  bool isOwnSite(LinkRecord record) => record.isOnSite(_publicBase);

  /// Löscht Daten und Eintrag.  Idempotent.  Wirft [LinkElsewhereException], wenn der Link unter
  /// einer anderen Adresse liegt.
  /// WHY Reihenfolge: erst die Daten; scheitert der zweite Schritt, bleibt nur ein Eintrag ohne
  /// Daten, den die Pflege beim Ablauf entfernt.
  Future<void> revoke(LinkRecord record) async {
    if (!isOwnSite(record)) {
      throw LinkElsewhereException(record.linkId);
    }
    await _uploadDav.deleteDir(LinkPaths.linkDir(record.linkId));
    await _groupDav.deleteFile(ServerPaths.linkRecordFile(record.linkId));
  }

  // --- Tägliche Pflege (L6b, L7) ---

  Future<LinkMaintenance> maintain() async {
    final ({List<LinkRecord> records, DateTime serverTime}) read = await _readRecords();
    int expired = 0;
    final List<LinkRecord> tampered = <LinkRecord>[];
    // WHY nur eigene Adresse: Links unter einer anderen Adresse pflegt das Gerät, das sie
    // erreicht; hier gelöscht verschwände nur der Eintrag, die Daten blieben öffentlich.
    for (final LinkRecord record in read.records.where(isOwnSite)) {
      if (record.isExpiredAt(read.serverTime)) {
        await revoke(record);
        expired++;
      } else if (await _pageTampered(record)) {
        Log.d(_tag, 'Link ${record.linkId}: Entschlüsselungsseite verändert – widerrufen');
        await revoke(record);
        tampered.add(record);
      }
    }
    final int orphans = await _removeOrphans();
    return LinkMaintenance(expired: expired, tampered: tampered, orphans: orphans);
  }

  /// `true` nur, wenn sicher eine ANDERE Seite als beim Erstellen vorliegt – über WebDAV ODER
  /// über die öffentliche Adresse.  Nicht erreichbar → `false`.
  /// WHY beide Wege: öffentlich prüft, was Empfänger bekommen; WebDAV lässt sich nicht täuschen,
  /// indem die Website der App (erkennbar an Adresse/Kennung) die echte Seite zeigt.
  Future<bool> _pageTampered(LinkRecord record) async {
    bool differs(Uint8List? bytes) =>
        bytes != null &&
        !constantTimeEquals(
          Uint8List.fromList(hash.sha256.convert(bytes).bytes),
          record.pageSha256,
        );
    final Uint8List? stored = await _uploadDav.get(
      LinkPaths.page(record.linkId),
      maxBytes: config.linkPageMaxBytes,
    );
    return differs(stored) || differs(await _fetchPublic(record.pageUrl, config.linkPageMaxBytes));
  }

  /// Halbe Links: Marke ohne Eintrag, älter als [config.linkAbandonedAge] → Daten und Marke
  /// löschen.  WHY über Marken statt über `s/`: Ordner anderer Gruppen, neuerer App-Versionen
  /// oder nicht lesbarer Einträge bleiben unberührt (Prüfung M3).
  Future<int> _removeOrphans() async {
    final DavListing? links = await _groupDav.list(ServerPaths.linksDir);
    if (links == null) {
      return 0;
    }
    final Set<String> recorded = links.children
        .map((DavEntry e) => ServerPaths.linkIdOf(e.name))
        .whereType<String>()
        .toSet();
    int removed = 0;
    for (final DavEntry entry in links.children) {
      final String? linkId = ServerPaths.linkPendingIdOf(entry.name);
      final DateTime? modified = entry.modified;
      final bool abandoned =
          linkId != null &&
          modified != null &&
          links.serverTime.difference(modified) > config.linkAbandonedAge;
      if (abandoned) {
        if (!recorded.contains(linkId)) {
          await _uploadDav.deleteDir(LinkPaths.linkDir(linkId));
          removed++;
        }
        await _groupDav.deleteFile(ServerPaths.linkPendingFile(linkId));
      }
    }
    return removed;
  }

  // --- Hilfen ---

  /// GET ohne Zugangsdaten und ohne Weiterleitung.  `null` bei Fehler, Nicht-200 oder zu groß.
  Future<Uint8List?> _fetchPublic(Uri uri, int maxBytes) async =>
      switch (await _fetchPublicResult(uri, maxBytes)) {
        _Served(:final Uint8List body) => body,
        _NotServed() || _NoAnswer() => null,
      };

  /// Wie [_fetchPublic], unterscheidet aber „antwortet nicht" von „liefert nicht".
  Future<_PublicFetch> _fetchPublicResult(Uri uri, int maxBytes) async {
    try {
      final http.Request request = http.Request('GET', uri)..followRedirects = false;
      final http.StreamedResponse response = await _http
          .send(request)
          .timeout(config.metaRequestTimeout);
      if (response.statusCode != 200) {
        Log.d(_tag, 'Öffentlicher Abruf $uri: Status ${response.statusCode}');
        await response.stream.drain<void>();
        return const _NotServed();
      }
      final BytesBuilder body = BytesBuilder(copy: false);
      await for (final List<int> block in response.stream.timeout(config.metaRequestTimeout)) {
        body.add(block);
        if (body.length > maxBytes) {
          return const _NotServed();
        }
      }
      return _Served(body.takeBytes());
    } on Exception catch (e) {
      Log.d(_tag, 'Öffentlicher Abruf $uri scheitert: $e');
      return const _NoAnswer();
    }
  }

  static Future<void> _ignoreFailure(Future<void> Function() action) async {
    try {
      await action();
    } on Exception catch (e) {
      Log.d(_tag, 'Aufräumen scheitert (folgt später): $e');
    }
  }
}

/// Ergebnis eines öffentlichen Abrufs.
sealed class _PublicFetch {
  const _PublicFetch();
}

class _Served extends _PublicFetch {
  const _Served(this.body);

  final Uint8List body;
}

/// Antwort kam, aber nicht 200 oder zu groß.
class _NotServed extends _PublicFetch {
  const _NotServed();
}

/// Keine Antwort: Netz-, DNS-, Zertifikatsfehler oder Zeitüberschreitung.
class _NoAnswer extends _PublicFetch {
  const _NoAnswer();
}
