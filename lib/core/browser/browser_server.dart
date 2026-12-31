// WHAT: Kleiner Web-Server für „Mit Person in der Nähe teilen" (PLAN D42): eine Seite zum Hochladen ODER Herunterladen genau der gewählten Inhalte, nur unter einem Einmal-Token.
// WHY: eigener Server statt Direktweg-Port, weil der Direktweg nur Gruppengeräten antwortet (D26).
// Eng begrenzte Ausnahme: nur solange der Bildschirm offen ist, nur an einer Adresse (WLAN oder App-Hotspot), nach dem ersten Erfolg oder Leerlauf wieder zu.
// Alle Inhalte Ende-zu-Ende verschlüsselt mit dem Schlüssel aus dem Link-Fragment (`browser_wire.dart`).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/browser/announcement.dart';
import 'package:simpleshare/core/browser/browser_wire.dart';
import 'package:simpleshare/core/browser/net_path.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/net/socket_gate.dart';
import 'package:simpleshare/core/net/tracked_socket.dart';
import 'package:simpleshare/core/protocol/models.dart';

const String _tag = 'browser';

/// Die Seite: HTML, Skripte und Stil als getrennte Dateien.  WHY getrennt: CSP `'self'` ohne
/// Hashes und ohne `unsafe-inline`.
class BrowserPage {
  const BrowserPage({
    required this.html,
    required this.script,
    required this.wire,
    required this.cipher,
    required this.style,
  });

  final String html;

  /// `app.js`: Oberfläche.
  final String script;

  /// `wire.js`: Format und Anfragen (Gegenstück zu `browser_wire.dart`).
  final String wire;

  /// `noble-aes.js`: AES-GCM (`tool/browser_noble.sh`).
  final String cipher;
  final String style;
}

sealed class BrowserOffer {
  const BrowserOffer();
}

/// Browser lädt hoch.  [decide] = Rückfrage beim Nutzer (U4).  Dateien landen in [dir].
final class ReceiveOffer extends BrowserOffer {
  const ReceiveOffer({required this.limits, required this.dir, required this.decide});

  final AnnounceLimits limits;
  final Directory dir;
  final Future<bool> Function(Announcement announcement) decide;
}

class OfferedFile {
  const OfferedFile({required this.path, required this.name, required this.size});

  final String path;

  /// Bereinigt (kommt aus der eigenen Outbox).
  final String name;
  final int size;
}

/// Browser lädt genau [files] und/oder [text] herunter (B7).
final class SendOffer extends BrowserOffer {
  const SendOffer({required this.files, required this.text});

  final List<OfferedFile> files;
  final String? text;
}

class ReceivedFile {
  const ReceivedFile({required this.path, required this.name, required this.size});

  final String path;
  final String name;
  final int size;
}

/// Wie eine Sitzung endet.  Danach ist der Port zu.
sealed class BrowserOutcome {
  const BrowserOutcome();
}

final class Received extends BrowserOutcome {
  const Received({required this.files, required this.text, required this.sender});

  final List<ReceivedFile> files;
  final String? text;
  final String? sender;
}

/// Der Browser hat alles entschlüsselt und meldet das (verschlüsselt) zurück.
final class Delivered extends BrowserOutcome {
  const Delivered();
}

/// Abgelehnt oder ohne Antwort (U4).
final class Declined extends BrowserOutcome {
  const Declined();
}

final class IdleTimeout extends BrowserOutcome {
  const IdleTimeout();
}

/// Von außen beendet (Bildschirm zu, Netz weg).
final class Stopped extends BrowserOutcome {
  const Stopped();
}

/// Fortschritt der Übertragung in Bytes.
typedef BrowserProgress = void Function(int bytes, int total);

/// Offene Verbindungen gesamt und je Absender (N7).
class _Connections {
  final Map<String, int> _open = <String, int>{};
  int _total = 0;

  /// Umhüllter Socket, der beim Schließen zurückzählt; `null` = Grenze erreicht.
  Socket? admit(Socket socket) {
    final String peer = socket.remoteAddress.address;
    final int mine = _open[peer] ?? 0;
    if (_total >= config.browserMaxConnections || mine >= config.browserMaxConnectionsPerPeer) {
      return null;
    }
    _open[peer] = mine + 1;
    _total++;
    return TrackedSocket(socket, () => _release(peer));
  }

  void _release(String peer) {
    _total--;
    final int left = (_open[peer] ?? 1) - 1;
    if (left <= 0) {
      _open.remove(peer);
    } else {
      _open[peer] = left;
    }
  }
}

class BrowserServer {
  BrowserServer._(
    this.path,
    this._wire,
    this._offer,
    this._page,
    this._policy,
    this._idle,
    this._decisionTimeout,
    this._requestLimit,
    this._chunkBytes,
    this._onProgress,
  );

  /// Lauscht nur an [path] auf einem freien Port; nur Absender aus dessen Netz kommen durch.
  static Future<BrowserServer> start({
    required NetPath path,
    required BrowserOffer offer,
    required BrowserPage page,
    required PeerPolicy policy,
    Duration idle = config.browserIdle,
    Duration decisionTimeout = config.browserDecisionTimeout,
    Duration requestLimit = config.browserRequestLimit,
    Duration sessionMax = config.browserSessionMax,
    int chunkBytes = config.browserChunkBytes,
    BrowserProgress? onProgress,
  }) async {
    final BrowserServer server = BrowserServer._(
      path,
      WireSession(key: randomBytes(aeadKeyBytes), token: randomId()),
      offer,
      page,
      policy,
      idle,
      decisionTimeout,
      requestLimit,
      chunkBytes,
      onProgress,
    );
    await server._gate.setAddresses(<InternetAddress>[path.address], 0);
    server._http = HttpServer.listenOn(server._gate)
      // WHY ohne Server-Kopf: verrät nichts über die Software.
      ..serverHeader = null
      ..autoCompress = false
      ..idleTimeout = config.browserStall;
    server._http.listen(server._handle, onError: (Object e) => Log.d(_tag, 'Verbindung: $e'));
    server._armIdle();
    server._deadline = Timer(sessionMax, () => server._finish(const IdleTimeout()));
    Log.d(_tag, 'offen an ${path.address.address}:${server._gate.port} (${path.way.name})');
    return server;
  }

  final NetPath path;
  final WireSession _wire;
  final BrowserOffer _offer;
  final BrowserPage _page;
  final PeerPolicy _policy;
  final Duration _idle;
  final Duration _decisionTimeout;
  final Duration _requestLimit;
  final int _chunkBytes;
  final BrowserProgress? _onProgress;
  final Completer<BrowserOutcome> _outcome = Completer<BrowserOutcome>();
  final _Connections _connections = _Connections();
  late final SocketGate _gate = SocketGate(_admit);
  late final HttpServer _http;

  Timer? _idleTimer;
  Timer? _deadline;
  int _active = 0;

  // Empfang: Zustand nach der Zusage.
  bool _announced = false;
  Announcement? _accepted;
  final Map<int, ReceivedFile> _done = <int, ReceivedFile>{};
  final Map<int, int> _nextChunk = <int, int>{};
  // Je Datei die zuletzt eingereihte Schreib-Runde.  WHY Kette statt Sperre: gesperrt wird erst
  // nach der Entschlüsselung; wer nur das Token kennt, hält so keinen Chunk fest (N6).
  final Map<int, Future<void>> _writing = <int, Future<void>>{};

  // Senden: ausgelieferte Chunks als `datei:chunk`.
  final Set<String> _served = <String>{};
  int _bytes = 0;

  /// `http://<adresse>:<port>/<token>/#<schlüssel>` – Inhalt des QR-Codes und des Links.
  /// WHY Schlüssel im Fragment: der Browser schickt ihn nie mit; die Seite liest ihn lokal.
  Uri get url => Uri(
    scheme: 'http',
    host: path.address.address,
    port: _gate.port,
    path: '/${_wire.token}/',
    fragment: encodeSessionKey(_wire.key),
  );

  Future<BrowserOutcome> get outcome => _outcome.future;

  /// Beendet die Sitzung; laufende Verbindungen werden getrennt.
  Future<void> stop() => _finish(const Stopped());

  Future<void> _finish(BrowserOutcome outcome) async {
    if (_outcome.isCompleted) {
      return;
    }
    _idleTimer?.cancel();
    _deadline?.cancel();
    _outcome.complete(outcome);
    Log.d(_tag, 'zu: ${outcome.runtimeType}');
    // WHY nicht hart nach Erfolg: die letzte Antwort soll den Browser noch erreichen; der Port
    // nimmt trotzdem sofort nichts Neues mehr an.
    final bool success = outcome is Received || outcome is Delivered || outcome is Declined;
    await _http.close(force: !success);
    // WHY eigens: `HttpServer.close` schließt einen über `listenOn` übergebenen Socket nicht.
    await _gate.close();
    if (outcome is! Received) {
      await _deletePartial();
    }
  }

  /// Teildateien und – ohne Erfolg – auch fertige Dateien löschen.  WHY: nichts von einem Fremden
  /// bleibt liegen, wenn der Empfang nicht zustande kam.
  Future<void> _deletePartial() async {
    if (_offer case ReceiveOffer(:final Directory dir) when dir.existsSync()) {
      for (final FileSystemEntity entry in dir.listSync()) {
        // WHY ohne Fehler bei „schon weg": ein abgebrochener Upload löscht seine Teildatei selbst.
        try {
          await entry.delete();
        } on FileSystemException catch (e) {
          Log.d(_tag, 'Aufräumen: $e');
        }
      }
    }
  }

  /// Leerlauf neu starten – nur nach einer gültig entschlüsselten Anfrage.  WHY: wer nur das Token
  /// kennt, hält die Sitzung so nicht offen.  WHY ohne Rücksicht auf laufende Anfragen: jede
  /// gültige endet innerhalb ihrer Frist, die kürzer ist als der Leerlauf.
  void _armIdle() {
    _idleTimer?.cancel();
    if (!_outcome.isCompleted) {
      _idleTimer = Timer(_idle, () => _finish(const IdleTimeout()));
    }
  }

  /// Entschlüsselt [sealed]; Erfolg zählt als Lebenszeichen.  Wirft [AeadException].
  Future<Uint8List> _open(WireSlot slot, Uint8List sealed) async {
    final Uint8List plain = await _wire.open(slot, sealed);
    _armIdle();
    return plain;
  }

  // --- Schranke vor dem ersten Byte: Adresse, Netz, Verbindungszahl ---

  Socket? _admit(Socket socket) {
    final InternetAddress remote = socket.remoteAddress;
    final bool allowed =
        !_outcome.isCompleted && _policy.kindOf(remote) == AddressKind.lan && path.contains(remote);
    return allowed ? _connections.admit(socket) : null;
  }

  // --- Anfragen ---

  Future<void> _handle(HttpRequest request) async {
    final _Route? route;
    try {
      route = _route(request);
    } on Object catch (e) {
      // Kaputte Prozent-Kodierung oder sonst unlesbarer Pfad: wie ein Fremder behandeln.
      Log.d(_tag, 'Pfad: $e');
      await _drop(request);
      return;
    }
    if (route == null || _active >= config.browserMaxRequests || _outcome.isCompleted) {
      await _drop(request);
      return;
    }
    _active++;
    try {
      await route(request);
    } on AeadException catch (e) {
      // WHY ohne Antwort: wer den Schlüssel nicht hat, erfährt nichts (N6).
      Log.d(_tag, 'nicht entschlüsselbar: ${e.message}');
      await _drop(request);
    } on Object catch (e) {
      Log.d(_tag, 'Anfrage: $e');
      await _drop(request);
    } finally {
      _active--;
    }
  }

  /// Welche Antwort zu dieser Anfrage gehört.  `null` = Fremder oder Unsinn → kein Byte.
  _Route? _route(HttpRequest request) {
    final List<String> parts = request.uri.pathSegments;
    if (parts.isEmpty || !_sameToken(parts.first) || request.uri.hasQuery) {
      return null;
    }
    final List<String> rest = parts.sublist(1);
    final BrowserOffer offer = _offer;
    _Route asset(String body, String type) =>
        (HttpRequest r) => _text(r, body, type);
    return switch ((request.method, rest)) {
      ('GET', <String>[] || <String>['']) => asset(_page.html, 'text/html; charset=utf-8'),
      ('GET', <String>['app.js']) => asset(_page.script, _js),
      ('GET', <String>['wire.js']) => asset(_page.wire, _js),
      ('GET', <String>['noble-aes.js']) => asset(_page.cipher, _js),
      ('GET', <String>['app.css']) => asset(_page.style, 'text/css; charset=utf-8'),
      ('POST', <String>['info']) => _info,
      ('POST', <String>['announce']) when offer is ReceiveOffer => (HttpRequest r) => _announce(
        r,
        offer,
      ),
      ('PUT', <String>['file', final String file, final String chunk]) when offer is ReceiveOffer =>
        (HttpRequest r) => _upload(r, offer, file, chunk),
      ('POST', <String>['get', final String file, final String chunk]) when offer is SendOffer => (
        HttpRequest r,
      ) => _download(r, offer, file, chunk),
      ('POST', <String>['done']) when offer is SendOffer => (HttpRequest r) => _delivered(r, offer),
      _ => null,
    };
  }

  static const String _js = 'text/javascript; charset=utf-8';

  /// WHY Vergleich ohne frühen Ausstieg: die Laufzeit verrät nicht, wie viele Zeichen stimmen.
  /// WHY UTF-8: ein Pfad darf jedes Zeichen enthalten; ASCII würfe bei „ä".
  bool _sameToken(String candidate) {
    final Uint8List given = utf8.encode(candidate);
    final Uint8List own = utf8.encode(_wire.token);
    return given.length == own.length && constantTimeEquals(given, own);
  }

  /// Leere, verschlüsselte Anfrage (Beweis des Schlüssels).  Wirft [AeadException].
  Future<void> _proof(HttpRequest request, WireSlot slot) async =>
      _open(slot, await _readSmall(request, browserWireOverhead, _requestLimit));

  Future<void> _info(HttpRequest request) async {
    await _proof(request, const WireSlot(WireDirection.up, WireOp.info));
    final Map<String, Object?> info = switch (_offer) {
      ReceiveOffer(:final AnnounceLimits limits) => <String, Object?>{
        'mode': 'receive',
        'chunkBytes': _chunkBytes,
        'maxBytes': limits.maxBytes,
        'maxFiles': limits.maxFiles,
        'maxTextBytes': limits.maxTextBytes,
      },
      SendOffer(:final List<OfferedFile> files, :final String? text) => <String, Object?>{
        'mode': 'send',
        'chunkBytes': _chunkBytes,
        'files': <Object?>[
          for (final OfferedFile f in files) <String, Object?>{'name': f.name, 'size': f.size},
        ],
        'text': text,
      },
    };
    await _sealed(
      request,
      await _wire.sealJson(const WireSlot(WireDirection.down, WireOp.info), info),
    );
  }

  Future<void> _announce(HttpRequest request, ReceiveOffer offer) async {
    final int max = config.browserAnnounceMaxBytes + browserWireOverhead;
    final Uint8List body = await _readSmall(request, max, _requestLimit + _transferLimit(max));
    final Uint8List plain = await _open(const WireSlot(WireDirection.up, WireOp.announce), body);
    final Announcement announcement;
    try {
      announcement = parseAnnouncement(jsonDecode(utf8.decode(plain)), offer.limits);
    } on FormatException catch (e) {
      Log.d(_tag, 'Ankündigung ungültig: ${e.message}');
      await _status(request, HttpStatus.badRequest, bodyRead: true);
      return;
    }
    // WHY erst nach gültiger Entschlüsselung und ohne await bis zum Setzen: nur eine echte
    // Ankündigung zählt als „die eine je Sitzung" – wer nur das Token kennt, sperrt nichts.
    if (_announced) {
      await _status(request, HttpStatus.conflict, bodyRead: true);
      return;
    }
    _announced = true;
    final bool yes = await offer
        .decide(announcement)
        .timeout(_decisionTimeout, onTimeout: () => false);
    if (!yes) {
      await _status(request, HttpStatus.forbidden, bodyRead: true);
      await _finish(const Declined());
      return;
    }
    _accepted = announcement;
    await _status(request, HttpStatus.noContent, bodyRead: true);
    await _completeIfReceived();
  }

  /// Datei- und Chunk-Nummer aus dem Pfad; `null` = ungültig.
  (int, int)? _indices(String rawFile, String rawChunk, List<int> sizes) {
    final int? file = int.tryParse(rawFile);
    final int? chunk = int.tryParse(rawChunk);
    if (file == null ||
        chunk == null ||
        rawFile != '$file' ||
        rawChunk != '$chunk' ||
        file < 0 ||
        file >= sizes.length ||
        chunk < 0 ||
        chunk >= wireChunkCount(sizes[file], _chunkBytes)) {
      return null;
    }
    return (file, chunk);
  }

  WireSlot _chunkSlot(WireDirection direction, WireOp op, int size, int file, int chunk) =>
      WireSlot(
        direction,
        op,
        file: file,
        chunk: chunk,
        last: chunk == wireChunkCount(size, _chunkBytes) - 1,
      );

  Future<void> _upload(
    HttpRequest request,
    ReceiveOffer offer,
    String rawFile,
    String rawChunk,
  ) async {
    final Announcement? accepted = _accepted;
    if (accepted == null) {
      await _status(request, HttpStatus.conflict);
      return;
    }
    final List<int> sizes = accepted.files.map((AnnouncedFile f) => f.size).toList();
    final (int, int)? at = _indices(rawFile, rawChunk, sizes);
    if (at == null) {
      await _status(request, HttpStatus.badRequest);
      return;
    }
    final (int file, int chunk) = at;
    // WHY Sprung nach vorn früh abweisen: `_nextChunk` wächst nur nach gültiger Entschlüsselung.
    if (chunk > (_nextChunk[file] ?? 0)) {
      await _status(request, HttpStatus.conflict);
      return;
    }
    final int size = sizes[file];
    final int length = wireChunkLength(size, _chunkBytes, chunk);
    final Uint8List sealed = await _readSmall(
      request,
      length + browserWireOverhead,
      _transferLimit(length),
    );
    final Uint8List plain = await _open(
      _chunkSlot(WireDirection.up, WireOp.file, size, file, chunk),
      sealed,
    );
    if (plain.length != length) {
      await _status(request, HttpStatus.badRequest, bodyRead: true);
      return;
    }
    final int status = await _inOrder(file, () async {
      // WHY erst hier prüfen: eine Anfrage davor in der Kette kann `_nextChunk` erhöht haben.
      final int next = _nextChunk[file] ?? 0;
      if (chunk > next) {
        return HttpStatus.conflict;
      }
      // WHY schon angenommener Chunk → Erfolg ohne Schreiben: ging nur die Antwort verloren,
      // wiederholt der Browser; geschrieben wird trotzdem jeder Chunk genau einmal.
      if (chunk == next) {
        await _store(offer, accepted, file, chunk, plain);
      }
      return HttpStatus.noContent;
    });
    await _status(request, status, bodyRead: true);
    await _completeIfReceived();
  }

  /// Führt [step] für [file] erst aus, wenn jede zuvor eingereihte Runde fertig ist.
  Future<int> _inOrder(int file, Future<int> Function() step) async {
    final Future<void> previous = _writing[file] ?? Future<void>.value();
    final Completer<void> mine = Completer<void>();
    _writing[file] = mine.future;
    try {
      await previous;
      return await step();
    } finally {
      mine.complete();
    }
  }

  Future<void> _store(
    ReceiveOffer offer,
    Announcement accepted,
    int file,
    int chunk,
    Uint8List plain,
  ) async {
    // WHY: nach dem Sitzungsende ist der Ordner aufgeräumt; nichts kommt mehr hinzu.
    if (_outcome.isCompleted) {
      throw StateError('Sitzung schon beendet');
    }
    final int size = accepted.files[file].size;
    final int offset = chunk * _chunkBytes;
    final File part = File('${offer.dir.path}/$file.part');
    // WHY Kürzen auf die Stelle des Chunks: ein halb geschriebener Versuch (Speicher voll) hängt
    // sonst beim nächsten doppelt an.
    final RandomAccessFile out = await part.open(
      mode: chunk == 0 ? FileMode.write : FileMode.append,
    );
    try {
      await out.truncate(offset);
      await out.setPosition(offset);
      await out.writeFrom(plain);
      await out.flush();
    } finally {
      await out.close();
    }
    _nextChunk[file] = chunk + 1;
    _progress(plain.length, accepted.totalBytes);
    if (chunk == wireChunkCount(size, _chunkBytes) - 1) {
      final int written = await part.length();
      if (written != size) {
        throw StateError('Datei $file: $written statt $size Bytes');
      }
      final File done = await part.rename('${offer.dir.path}/$file');
      _done[file] = ReceivedFile(path: done.path, name: accepted.files[file].name, size: size);
    }
  }

  Future<void> _completeIfReceived() async {
    final Announcement? accepted = _accepted;
    if (accepted == null || _done.length < accepted.files.length) {
      return;
    }
    await _finish(
      Received(
        files: <ReceivedFile>[for (int i = 0; i < accepted.files.length; i++) _done[i]!],
        text: accepted.text,
        sender: accepted.sender,
      ),
    );
  }

  Future<void> _download(
    HttpRequest request,
    SendOffer offer,
    String rawFile,
    String rawChunk,
  ) async {
    final List<int> sizes = offer.files.map((OfferedFile f) => f.size).toList();
    final (int, int)? at = _indices(rawFile, rawChunk, sizes);
    if (at == null) {
      await _status(request, HttpStatus.badRequest);
      return;
    }
    final (int file, int chunk) = at;
    final int size = sizes[file];
    await _proof(request, _chunkSlot(WireDirection.up, WireOp.get, size, file, chunk));
    final int length = wireChunkLength(size, _chunkBytes, chunk);
    final RandomAccessFile source = await File(offer.files[file].path).open();
    final Uint8List plain;
    try {
      await source.setPosition(chunk * _chunkBytes);
      plain = await source.read(length);
    } finally {
      await source.close();
    }
    if (plain.length != length) {
      throw StateError('Datei $file kürzer als angeboten'); // WHY Nummer: Logs nennen nie Namen
    }
    request.response.deadline = _transferLimit(length);
    await _sealed(
      request,
      await _wire.seal(_chunkSlot(WireDirection.down, WireOp.file, size, file, chunk), plain),
    );
    // WHY nur beim ersten Mal zählen: ein wiederholter Abruf (Netzfehler) läuft nicht über 100 %.
    if (_served.add('$file:$chunk')) {
      _progress(length, sizes.fold(0, (int sum, int s) => sum + s));
    }
  }

  /// Browser meldet: alles entschlüsselt.  Nur gültig, wenn jeder Chunk ausgeliefert wurde.
  Future<void> _delivered(HttpRequest request, SendOffer offer) async {
    await _proof(request, const WireSlot(WireDirection.up, WireOp.done));
    final int chunks = offer.files.fold(
      0,
      (int sum, OfferedFile f) => sum + wireChunkCount(f.size, _chunkBytes),
    );
    if (_served.length < chunks) {
      await _status(request, HttpStatus.conflict, bodyRead: true);
      return;
    }
    await _status(request, HttpStatus.noContent, bodyRead: true);
    await _finish(const Delivered());
  }

  /// Höchstdauer einer Übertragung: Grundzeit + Größe / Mindesttempo.
  static Duration _transferLimit(int size) =>
      config.browserTransferBase +
      Duration(seconds: size ~/ config.browserTransferMinBytesPerSecond);

  void _progress(int add, int total) {
    _bytes += add;
    _onProgress?.call(_bytes, total);
  }

  // --- Antworten ---

  /// Liest höchstens [max] Bytes; mehr → [FormatException].  Der ganze Inhalt muss in [limit]
  /// ankommen.  WHY Frist je Anfrage: ein Byte alle 29 s hielte sonst einen Anfrage-Platz fest.
  static Future<Uint8List> _readSmall(HttpRequest request, int max, Duration limit) async {
    if (request.contentLength > max) {
      throw const FormatException('Anfrage zu groß');
    }
    final BytesBuilder body = BytesBuilder(copy: false);
    await request
        .timeout(config.browserStall)
        .forEach((List<int> chunk) {
          if (body.length + chunk.length > max) {
            throw const FormatException('Anfrage zu groß');
          }
          body.add(chunk);
        })
        .timeout(limit, onTimeout: () => throw const FormatException('Zu langsam'));
    return body.takeBytes();
  }

  /// Kopfzeilen für jede Antwort mit Inhalt.
  static void _secure(HttpResponse response) {
    final HttpHeaders h = response.headers;
    h.set(
      'content-security-policy',
      "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; "
          "img-src 'self' data: blob:; form-action 'none'; base-uri 'none'; "
          "frame-ancestors 'none'",
    );
    h.set('x-content-type-options', 'nosniff');
    h.set('referrer-policy', 'no-referrer');
    h.set('cache-control', 'no-store');
    h.set('x-frame-options', 'DENY');
  }

  static Future<void> _text(HttpRequest request, String body, String type) async {
    // WHY lesen: GET hat keinen Inhalt; einer mit Inhalt wird so begrenzt verworfen.
    await _readSmall(request, 0, config.browserRequestLimit);
    final HttpResponse response = request.response;
    _secure(response);
    response.headers.set('content-type', type);
    response.write(body);
    await response.close();
  }

  /// Verschlüsselte Antwort.  WHY octet-stream: wird nie als Seite gedeutet.
  static Future<void> _sealed(HttpRequest request, Uint8List body) async {
    final HttpResponse response = request.response;
    _secure(response);
    response.headers.contentType = ContentType.binary;
    response.contentLength = body.length;
    response.add(body);
    await response.close();
  }

  /// [bodyRead] = der Inhalt der Anfrage wurde schon gelesen.
  static Future<void> _status(HttpRequest request, int status, {bool bodyRead = false}) async {
    // WHY Rest lesen: sonst bricht der Browser die Antwort mit „Verbindung zurückgesetzt" ab.
    if (!bodyRead) {
      // WHY trennen statt lesen: einen großen oder unbegrenzten Inhalt abzuweisen, darf keine
      // Zeit und keinen Platz kosten.
      final int length = request.contentLength;
      if (length < 0 || length > config.browserAnnounceMaxBytes) {
        await _drop(request);
        return;
      }
      try {
        await request.timeout(config.browserStall).drain<void>();
      } on Object catch (e) {
        Log.d(_tag, 'Rest verwerfen: $e');
      }
    }
    request.response.statusCode = status;
    _secure(request.response);
    await request.response.close();
  }

  /// Trennt ohne ein einziges Byte Antwort (wie der Direktweg, D26).
  static Future<void> _drop(HttpRequest request) async {
    try {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
    } on Object catch (e) {
      Log.d(_tag, 'Trennen: $e');
    }
  }
}

typedef _Route = Future<void> Function(HttpRequest request);
