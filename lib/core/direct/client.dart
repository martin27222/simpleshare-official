// WHAT: Direktweg, Sender-Seite: `hello`, Manifest, fehlende Chunks, `commit` (PROTOCOL §6).
// WHY: nur `dart: io`: kein Zusatzpaket auf dem Weg, der im LAN erreichbar ist (PLAN §4).  Diese Datei entscheidet nichts: Weg und Element sind vorgegeben, das Ergebnis ist ein Fakt.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/direct/wire.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/sync/progress.dart';

const String _tag = 'direct-client';

sealed class DirectResult {
  const DirectResult();
}

/// Empfänger hat alles und antwortet mit seiner Bestätigung (`ack-<deviceId>.bin`, ungeprüft).
final class DirectDelivered extends DirectResult {
  const DirectDelivered(this.ack);

  final Uint8List ack;
}

/// Empfänger ist da, nimmt dieses Element aber nicht direkt an (PLAN D11) → WebDAV.
final class DirectRefused extends DirectResult {
  const DirectRefused();
}

/// Empfänger hat abgebrochen und antwortet mit seiner Absage (Bestätigung mit `declined`,
/// ungeprüft; PROTOCOL §6 „Abbrechen").
final class DirectDeclined extends DirectResult {
  const DirectDeclined(this.ack);

  final Uint8List ack;
}

/// Dieses Gerät hat abgebrochen (`stop`); dem Empfänger wurde das gemeldet, soweit er erreichbar war.
final class DirectStopped extends DirectResult {
  const DirectStopped();
}

/// Angehalten, weil ein schnellerer Weg da ist; der Empfänger behält seinen Teil (D38).
final class DirectSwitched extends DirectResult {
  const DirectSwitched();
}

/// Nicht erreichbar, abgebrochen oder unbrauchbare Antwort → nächster Weg.
final class DirectFailed extends DirectResult {
  const DirectFailed(this.fault);

  final DirectFault fault;
}

/// Gültige Sitzung mit einem Gerät, dessen Identität per Signatur geprüft ist.
class DirectSession {
  const DirectSession._(this.route, this.token);

  final DirectRoute route;
  final String token;
}

/// Abbruch ohne Schritt: der Aufrufer ([DirectClient.send]) weiß, bei welchem Schritt.
class _Broken implements Exception {
  const _Broken(this.problem, {this.connected = false});

  final DirectProblem problem;

  /// Verbindung kam zustande (Gegenüber hat danach getrennt oder geschwiegen).
  final bool connected;
}

/// Ergebnis von [DirectClient.probe].
typedef HelloProbe = ({DirectSession? session, bool connected});

class _Reply {
  const _Reply(this.status, this.body);

  final int status;
  final Uint8List body;
}

class DirectClient {
  DirectClient({
    required this.identity,
    required this.policy,
    required this.ownPort,
    required this.stall,
  }) : _http = HttpClient()
         ..connectionTimeout = config.directConnectTimeout
         ..idleTimeout = config.directConnectionIdle
         ..autoUncompress = false
         ..userAgent = null
         // WHY: nie über einen Proxy aus der Umgebung – der Direktweg bleibt im eigenen Netz.
         ..findProxy = ((Uri _) => 'DIRECT');

  final Identity identity;
  final PeerPolicy policy;

  /// Port, auf dem dieses Gerät gerade selbst direkt empfängt; `null` = gar nicht (PLAN D27).
  final int? Function() ownPort;

  /// Abbruch einer Anfrage, wenn so lange kein Byte vorankommt (`config.directStall`).
  final Duration stall;
  final HttpClient _http;

  void close() => _http.close(force: true);

  /// Ist dort überhaupt ein Port offen?  Nur für den Scan (PROTOCOL §7); beweist nichts.
  Future<bool> canConnect(DirectRoute route) async {
    final InternetAddress? address = _allowed(route);
    if (address == null) {
      return false;
    }
    try {
      (await Socket.connect(address, route.port, timeout: config.scanConnectTimeout)).destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  /// `hello` (PROTOCOL §6 „Regeln Client").  `null` = unter dieser Adresse antwortet nicht [peer].
  Future<DirectSession?> hello(DirectRoute route, Peer peer) async =>
      (await probe(route, peer)).session;

  /// Wie [hello], sagt zusätzlich, ob überhaupt eine Verbindung zustande kam.  WHY: nur dann kann
  /// das Gegenüber einen Fehlversuch gezählt haben (Budget der Suche, Gegenprüfung Nacharbeit 1).
  Future<HelloProbe> probe(DirectRoute route, Peer peer) async {
    final Uint8List nonce = randomBytes(DirectWire.nonceBytes);
    try {
      final _Reply reply = await _call(
        'POST',
        route,
        DirectWire.helloPath,
        body: await sealJson(
          key: peer.keys.direct,
          aad: Aad.hello,
          json: HelloRequest(
            from: identity.deviceId,
            to: peer.id,
            nonce: nonce,
            port: ownPort(),
          ).toJson(),
        ),
        maxResponse: config.directMaxHelloBytes,
        stall: config.directHelloTimeout,
      );
      if (reply.status != HttpStatus.ok) {
        return (session: null, connected: true);
      }
      final SignedEnvelope envelope = await openSigned(
        key: peer.keys.direct,
        aad: Aad.helloOk,
        sealed: reply.body,
      );
      final HelloReply answer = HelloReply.fromJson(envelope.body);
      // WHY alle drei: Absender per Signatur (kein Gruppenmitglied gibt sich als anderes aus),
      // Empfänger = dieses Gerät, Nonce = diese Anfrage (alte Antworten sind wertlos).
      final bool genuine =
          answer.from == peer.id &&
          answer.to == identity.deviceId &&
          constantTimeEquals(answer.nonce, nonce) &&
          await envelope.isSignedBy(peer.device.publicKey);
      return (session: genuine ? DirectSession._(route, answer.session) : null, connected: true);
    } on _Broken catch (e) {
      return (session: null, connected: e.connected);
    } on CodecException {
      return (session: null, connected: true);
    } on FormatException {
      return (session: null, connected: true);
    }
  }

  /// Überträgt ein Element.  Fragt zuerst, welche Chunks der Empfänger schon hat (Fortsetzen).
  /// [onBytes] erfährt gesendete Chunk-Bytes; Chunks, die schon da sind, zählen mit.
  /// [stop] wird vor jedem Chunk gefragt; `true` → Abbruch mit [sealedCancel] an den Empfänger.
  /// [switchRoute] ebenso; `true` → anhalten ohne Abbruch ([DirectSwitched]), der Empfänger
  /// behält seinen Teil.
  Future<DirectResult> send({
    required DirectRoute route,
    required Peer peer,
    required Manifest manifest,
    required Uint8List sealedManifest,
    required Future<Uint8List> Function(int index) sealedChunk,
    required ByteListener onBytes,
    required bool Function() stop,
    required bool Function() switchRoute,
    required Future<Uint8List> Function() sealedCancel,
  }) async {
    final DirectSession? session = await hello(route, peer);
    if (session == null) {
      return const DirectFailed(
        DirectFault(step: DirectStep.hello, problem: DirectProblem.noAnswer),
      );
    }
    // Schritt, an dem gerade gearbeitet wird; nennt im Fehlerfall die Stelle (Verlauf).
    DirectStep step = DirectStep.manifest;
    int? chunk;
    final String id = manifest.itemId;
    Future<_Reply> call(
      String method,
      String path, {
      Uint8List? body,
      int maxResponse = 0,
      ByteListener onBody = ignoreBytes,
    }) => _call(
      method,
      route,
      path,
      session: session.token,
      body: body,
      onBody: onBody,
      maxResponse: maxResponse,
      stall: stall,
    );
    DirectFault fault(DirectProblem problem, [int? status]) =>
        DirectFault(step: step, problem: problem, chunk: chunk, status: status);
    DirectResult? outcome(_Reply reply, int expected) => switch (reply.status) {
      final int s when s == expected => null,
      HttpStatus.conflict => const DirectRefused(),
      HttpStatus.gone => DirectDeclined(reply.body),
      final int s => DirectFailed(fault(DirectProblem.status, s)),
    };
    // WHY Antwort abwarten, Fehler aber egal: der Abbruch gilt hier schon; erreicht er den
    // Empfänger nicht, verwirft der seinen Teil später selbst (PROTOCOL §6 „Abbrechen").
    Future<DirectResult> stopNow() async {
      try {
        await call('DELETE', DirectWire.itemPath(id), body: await sealedCancel());
      } on _Broken catch (e) {
        Log.d(_tag, 'Abbruch $id nicht gemeldet: ${e.problem.name}');
      }
      return const DirectStopped();
    }

    try {
      DirectResult? stopped = outcome(
        await call(
          'PUT',
          DirectWire.manifestPath(id),
          body: sealedManifest,
          maxResponse: config.maxMetaBytes,
        ),
        HttpStatus.noContent,
      );
      if (stopped != null) {
        return stopped;
      }
      step = DirectStep.state;
      final _Reply state = await call(
        'GET',
        DirectWire.itemPath(id),
        maxResponse: config.maxListingBytes,
      );
      stopped = outcome(state, HttpStatus.ok);
      if (stopped != null) {
        return stopped;
      }
      final Set<int> present = ItemStateBody.decode(state.body, manifest.chunkCount);
      onBytes(
        present.map((int i) => sealedChunkLength(manifest, i)).fold(0, (int a, int b) => a + b),
      );
      for (int i = 0; i < manifest.chunkCount; i++) {
        if (present.contains(i)) {
          continue;
        }
        if (stop()) {
          return await stopNow();
        }
        if (switchRoute()) {
          return const DirectSwitched();
        }
        step = DirectStep.chunk;
        chunk = i;
        stopped = outcome(
          await call(
            'PUT',
            DirectWire.chunkPath(id, i),
            body: await sealedChunk(i),
            onBody: onBytes,
            maxResponse: config.maxMetaBytes,
          ),
          HttpStatus.noContent,
        );
        if (stopped != null) {
          return stopped;
        }
      }
      if (stop()) {
        return await stopNow();
      }
      step = DirectStep.commit;
      chunk = null;
      final _Reply committed = await call(
        'POST',
        DirectWire.commitPath(id),
        maxResponse: config.maxMetaBytes,
      );
      return outcome(committed, HttpStatus.ok) ?? DirectDelivered(committed.body);
    } on _Broken catch (e) {
      return DirectFailed(fault(e.problem));
    } on FormatException catch (e) {
      Log.d(_tag, 'Antwort unlesbar: ${e.message}');
      return DirectFailed(fault(DirectProblem.unreadable));
    }
  }

  /// Meldet [peer] außerhalb einer Übertragung, dass der Sender abbricht (PROTOCOL §6).
  /// `true` = der Empfänger hat die Meldung angenommen.  Best effort: jeder Fehler → `false`.
  Future<bool> cancel({
    required DirectRoute route,
    required Peer peer,
    required String itemId,
    required Uint8List sealedCancel,
  }) async {
    final DirectSession? session = await hello(route, peer);
    if (session == null) {
      return false;
    }
    try {
      final _Reply reply = await _call(
        'DELETE',
        route,
        DirectWire.itemPath(itemId),
        session: session.token,
        body: sealedCancel,
        maxResponse: 0,
        stall: stall,
      );
      return reply.status == HttpStatus.noContent;
    } on _Broken {
      return false;
    }
  }

  /// Geräteliste an einen Freund (PROTOCOL_FREUNDE §4).  `true` = angenommen.  Best effort.
  Future<bool> shareDevices({
    required DirectRoute route,
    required Peer peer,
    required Uint8List sealed,
  }) async {
    final DirectSession? session = await hello(route, peer);
    if (session == null) {
      return false;
    }
    try {
      final _Reply reply = await _call(
        'POST',
        route,
        DirectWire.friendDevicesPath,
        session: session.token,
        body: sealed,
        maxResponse: 0,
        stall: stall,
      );
      // WHY 409 auch: der Freund hat schon eine gleich neue oder neuere Liste; erneutes Senden
      // bei jedem Kontakt änderte nichts.
      return reply.status == HttpStatus.noContent || reply.status == HttpStatus.conflict;
    } on _Broken {
      return false;
    }
  }

  /// Ein Schritt der Kopplung (PROTOCOL_FREUNDE.md).  `null` = keine Antwort 200 (Fenster zu, abgelehnt,
  /// nicht erreichbar).  Geprüft wird die Antwort vom Aufrufer (`pair_client.dart`).
  Future<Uint8List?> pairCall(DirectRoute route, PairStep step, Uint8List body) async {
    try {
      final _Reply reply = await _call(
        'POST',
        route,
        DirectWire.pairPath(step),
        body: body,
        maxResponse: config.pairMaxBytes,
        stall: config.directHelloTimeout,
      );
      return reply.status == HttpStatus.ok ? reply.body : null;
    } on _Broken {
      return null;
    }
  }

  /// Nur private Adressen werden je angesprochen (PLAN D26).
  InternetAddress? _allowed(DirectRoute route) {
    final InternetAddress? address = InternetAddress.tryParse(route.ip);
    return address != null && policy.allows(address) ? address : null;
  }

  Future<_Reply> _call(
    String method,
    DirectRoute route,
    String path, {
    String? session,
    Uint8List? body,
    ByteListener onBody = ignoreBytes,
    required int maxResponse,
    required Duration stall,
  }) async {
    if (_allowed(route) == null) {
      throw const _Broken(DirectProblem.notPrivate);
    }
    HttpClientRequest? request;
    final _StallWatch watch = _StallWatch(stall);
    try {
      return await Future.any<_Reply>(<Future<_Reply>>[
        watch.expired,
        () async {
          final HttpClientRequest opened = request = await _http.open(
            method,
            route.ip,
            route.port,
            path,
          );
          watch.feed();
          opened.followRedirects = false;
          if (session != null) {
            opened.headers.set(DirectWire.sessionHeader, session);
          }
          opened.contentLength = body?.length ?? 0;
          if (body != null) {
            // In Stücken + flush: gezählt wird erst, was die Leitung abgenommen hat (Fortschritt).
            for (int at = 0; at < body.length; at += config.progressSliceBytes) {
              final int end = (at + config.progressSliceBytes).clamp(0, body.length);
              opened.add(Uint8List.sublistView(body, at, end));
              await opened.flush();
              watch.feed();
              onBody(end - at);
            }
          }
          final HttpClientResponse response = await opened.close();
          watch.feed();
          final BytesBuilder received = BytesBuilder(copy: false);
          await for (final List<int> part in response) {
            watch.feed();
            received.add(part);
            if (received.length > maxResponse) {
              throw const _Broken(DirectProblem.tooLarge);
            }
          }
          return _Reply(response.statusCode, received.takeBytes());
        }(),
      ]);
    } on TimeoutException {
      request?.abort();
      throw _Broken(DirectProblem.timeout, connected: request != null);
    } on IOException catch (e) {
      // SocketException, HttpException, TlsException: Verbindung fehlt oder brach ab.
      Log.d(_tag, '$method ${route.ip}:${route.port}$path: $e');
      throw _Broken(DirectProblem.connection, connected: request != null);
    } finally {
      watch.stop();
    }
  }
}

/// Wirft [TimeoutException], sobald [_limit] lang kein [feed] kam.
/// WHY Stillstand statt Gesamtdauer: ein stummer Abriss fällt nach Sekunden auf, ein langsamer,
/// aber laufender Weg (Tailnet über Relais) wird trotzdem nie abgebrochen.
final class _StallWatch {
  _StallWatch(this._limit) {
    _arm();
  }

  final Duration _limit;
  final Completer<_Reply> _expired = Completer<_Reply>();
  Timer? _timer;

  Future<_Reply> get expired => _expired.future;

  void feed() {
    _timer?.cancel();
    _arm();
  }

  void stop() {
    _timer?.cancel();
  }

  void _arm() {
    _timer = Timer(_limit, () => _expired.completeError(TimeoutException(null, _limit)));
  }
}
