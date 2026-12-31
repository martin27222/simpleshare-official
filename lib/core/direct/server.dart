// WHAT: Direktweg, Empfänger-Seite: kleiner HTTP-Server, der nur Geräten der eigenen Gruppe und Freunden antwortet (PLAN D26, D27, D45; PROTOCOL §6 „Regeln Server“).
// WHY: so streng: der Port ist die einzige Stelle, an der Fremde im Netz diese App erreichen.
// Reihenfolge der Schranken: Adresse → Verbindungszahl → Aufruf → Gruppenschlüssel → Session → Manifest (Signatur) → Chunk (Echtheit). Wer an einer scheitert, wird ohne Antwort getrennt. Entschieden wird hier nichts: ob ein Element angenommen wird, sagt `incomingVerdict`.

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/direct/wire.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/friends/device_share.dart';
import 'package:simpleshare/core/friends/pair_window.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/net/socket_gate.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/inbox.dart';
import 'package:simpleshare/core/sync/progress.dart';

const String _tag = 'direct-server';

/// Zustand des Geräts im Moment einer Anfrage (PLAN D9, D11).  Liefert die Plattform.
/// [friendMaxBytes]: größtes Element, das ein Freund senden darf.  WHY: ein Freund legt sonst
/// beliebig große Elemente ab, bevor der Nutzer gefragt wird (Gegenprüfung 2026-12-26, Fund 4).
typedef ReceiveConditions = ({bool foreground, int? askAbove, int friendMaxBytes});

/// Ein gültiges `hello` von [peer] kam von [address]; [port] = dessen eigener Empfangs-Port.
/// WHY Gegenüber statt ID: ein Gerät kann zu zwei Freundschaften gehören (Fund 5).
typedef HelloListener = void Function(Peer peer, InternetAddress address, int? port);

/// Geöffnetes `hello`: Inhalt (`null` = entschlüsselt, aber kein JSON) und, falls mit dem
/// Schlüssel eines Freundes geöffnet, dieser Freund.
typedef _OpenedHello = ({Map<String, Object?>? json, Peer? friend});

class _Session {
  _Session(this.token, this.peer, this.address, this.lastActive);

  final String token;

  /// Wer beim `hello` mit welchen Schlüsseln kam; alles in dieser Session gilt nur damit (E6).
  final Peer peer;
  final String address;

  String get from => peer.id;

  DateTime lastActive;

  /// Elemente, deren Manifest in dieser Session geprüft und angenommen wurde.
  final Map<String, Manifest> items = <String, Manifest>{};
}

/// Ein Element, das gerade direkt hereinkommt: Fortschritt + Wächter.
/// WHY Wächter: bricht der Sender zwischen zwei Chunks ab, kommt kein Aufruf mehr, der die
/// Anzeige beenden könnte.
class _Receiving {
  _Receiving(this.ticket, this._onStall) {
    touch();
  }

  final TransferTicket ticket;
  final void Function() _onStall;
  Timer? _timer;

  void touch() {
    _timer?.cancel();
    _timer = Timer(config.directProgressStall, _onStall);
  }

  void stop() => _timer?.cancel();
}

class _Failures {
  _Failures(this.since);

  final DateTime since;
  int count = 1;
}

class DirectServer {
  DirectServer._({
    required this.identity,
    required this.store,
    required this.inbox,
    required this.policy,
    required this.conditions,
    required this.onHello,
    required this.clock,
    required this.transfers,
    required this.pairing,
    required this.peers,
  });

  final Identity identity;

  /// Eigene Geräte und Freunde mit ihren Schlüsseln (PLAN D45).
  final Peers peers;
  final LocalStore store;
  final Inbox inbox;

  /// Meldet den Fortschritt eingehender Elemente (gleiche Anzeige wie beim WebDAV-Abruf).
  final TransferMonitor transfers;
  final PeerPolicy policy;
  final ReceiveConditions Function() conditions;
  final HelloListener onHello;
  final Clock clock;

  /// Fenster „Freund hinzufügen“; nur solange es offen ist, gibt es `/v1/pair/*` (PLAN D45).
  final PairWindow pairing;

  late final SocketGate _gate = SocketGate((Socket socket) => _admit(socket) ? socket : null);
  late final HttpServer _http;
  final Map<String, _Session> _sessions = <String, _Session>{};
  final Map<String, _Failures> _failures = <String, _Failures>{};
  final Map<String, _Receiving> _receiving = <String, _Receiving>{};

  int get port => _gate.port;

  /// Öffnet den Port an jeder Adresse aus [bindAddresses] – und nur dort (PLAN R11: nie an der
  /// Mobilfunk-Schnittstelle).  [port] 0 = freien Port wählen; alle Adressen teilen ihn sich.
  /// Er bleibt offen bis [close] (PLAN D27: nur solange der Direktempfang läuft).
  static Future<DirectServer> start({
    required Identity identity,
    required LocalStore store,
    required Inbox inbox,
    required PeerPolicy policy,
    required ReceiveConditions Function() conditions,
    required HelloListener onHello,
    required List<InternetAddress> bindAddresses,
    required int port,
    required TransferMonitor transfers,
    required PairWindow pairing,
    required Peers peers,
    Clock clock = systemClock,
  }) async {
    final DirectServer server = DirectServer._(
      identity: identity,
      store: store,
      inbox: inbox,
      policy: policy,
      conditions: conditions,
      onHello: onHello,
      clock: clock,
      transfers: transfers,
      pairing: pairing,
      peers: peers,
    );
    if (bindAddresses.isEmpty) {
      throw ArgumentError.value(bindAddresses, 'bindAddresses', 'mindestens eine Adresse nötig');
    }
    await server._gate.setAddresses(bindAddresses, port);
    server._http = HttpServer.listenOn(server._gate)
      ..serverHeader = null
      ..autoCompress = false
      ..idleTimeout = config.directConnectionIdle
      ..defaultResponseHeaders.clear();
    server._http.listen(server._handle, onError: (Object e) => Log.d(_tag, 'Verbindung: $e'));
    return server;
  }

  Future<void> close() async {
    _sessions.clear();
    for (final String id in _receiving.keys.toList()) {
      _stopReceiving(id)?.abort();
    }
    await _http.close(force: true);
    await _gate.close();
  }

  /// Lauscht ab jetzt genau an [addresses] (leer = an keiner).  Laufende Übertragungen gehen
  /// weiter; nur neue Verbindungen an entfernten Adressen gibt es nicht mehr.
  /// WHY statt schließen und neu öffnen: sonst risse ein Wechsel Vordergrund/Hintergrund die
  /// laufende Übertragung ab (gemessen: Tailnet → WebDAV ab Chunk 0).
  Future<void> rebind(List<InternetAddress> addresses) async {
    await _gate.setAddresses(addresses, _gate.port);
    // WHY: über eine noch offene Verbindung (Keep-Alive) käme sonst Neues auf einem Weg herein,
    // der als zu gilt (PLAN D27).  Nur Sessions mit laufendem Element bleiben.
    _sessions.removeWhere(
      (String _, _Session s) => _closedFor(s.address) && !s.items.keys.any(_receiving.containsKey),
    );
  }

  /// Lauscht keine Adresse auf dem Weg von [remote]: nur laufende Übertragungen zu Ende führen,
  /// nichts Neues annehmen (gilt auch für noch offene Keep-Alive-Verbindungen).
  bool _closedFor(String remote) => !policy.listensFor(remote, _gate.addresses);

  /// Adressen, an denen gerade gelauscht wird.
  List<String> get listening => _gate.addresses;

  // --- Schranke 1 und 2: Adresse, Sperre, Verbindungszahl (vor dem ersten Byte) ---

  bool _admit(Socket socket) {
    final InternetAddress remote = socket.remoteAddress;
    return policy.allows(remote) &&
        !_blocked(remote.address) &&
        _http.connectionsInfo().total < config.directMaxConnections;
  }

  bool _blocked(String address) {
    final _Failures? failures = _failures[address];
    if (failures == null) {
      return false;
    }
    if (clock().difference(failures.since) > config.directFailureWindow) {
      _failures.remove(address);
      return false;
    }
    return failures.count >= config.directMaxFailures;
  }

  /// Zählt einen Fehlversuch (PROTOCOL §6 Regel 7).
  void _fail(String address) {
    final DateTime now = clock();
    final _Failures? failures = _failures[address];
    if (failures != null && now.difference(failures.since) <= config.directFailureWindow) {
      failures.count++;
      return;
    }
    // WHY Deckel: die Liste darf nicht unbegrenzt wachsen, auch nicht bei vielen Adressen.
    if (_failures.length >= config.directMaxTrackedAddresses) {
      _failures.remove(_failures.keys.first);
    }
    _failures[address] = _Failures(now);
  }

  // --- Antworten ---

  /// Trennt ohne ein einziges Byte Antwort.
  /// WHY: ein Fremder erfährt nicht einmal, welche App hier läuft.
  Future<void> _drop(HttpRequest request) async {
    try {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
    } on Object catch (e) {
      Log.d(_tag, 'Trennen: $e');
    }
  }

  Future<void> _reply(HttpRequest request, int status, [Uint8List? body]) async {
    final HttpResponse response = request.response
      ..statusCode = status
      ..contentLength = body?.length ?? 0;
    if (body != null) {
      response.add(body);
    }
    await response.close();
  }

  /// Liest einen Körper, der höchstens [max] Byte lang ist und seine Länge vorab nennt.
  /// `null` = zu groß, ohne Länge, zu langsam oder abgebrochen.
  Future<Uint8List?> _body(
    HttpRequest request,
    int max, {
    ByteListener onBytes = ignoreBytes,
  }) async {
    final int length = request.contentLength;
    if (length < 0 || length > max) {
      return null;
    }
    final BytesBuilder received = BytesBuilder(copy: false);
    try {
      await for (final Uint8List part in request.timeout(config.directBodyStall)) {
        received.add(part);
        if (received.length > length) {
          return null;
        }
        onBytes(part.length);
      }
    } on TimeoutException {
      return null;
    } on IOException {
      return null;
    }
    return received.length == length ? received.takeBytes() : null;
  }

  /// Für Aufrufe, die keinen Körper haben dürfen (Stand, `commit`).
  /// WHY: einen ungelesenen Körper liest der HTTP-Server sonst bis zum Ende mit – beliebig lang.
  bool _hasNoBody(HttpRequest request) =>
      request.contentLength <= 0 && !request.headers.chunkedTransferEncoding;

  // --- Schranke 3: Aufruf ---

  Future<void> _handle(HttpRequest request) async {
    try {
      final InternetAddress? remote = request.connectionInfo?.remoteAddress;
      if (remote == null) {
        return await _drop(request);
      }
      switch (DirectWire.parse(request.method, request.uri)) {
        case null:
          _fail(remote.address);
          await _drop(request);
        case HelloCall() when _closedFor(remote.address):
          await _drop(request);
        case HelloCall():
          await _hello(request, remote);
        case PairCall(:final PairStep step):
          await _pair(request, step, remote);
        case FriendDevicesCall():
          final _Session? session = _sessionOf(request, remote.address);
          if (session == null) {
            _fail(remote.address);
            return await _drop(request);
          }
          await _friendDevices(request, session);
        case final ItemCall call:
          final _Session? session = _sessionOf(request, remote.address);
          if (session == null) {
            _fail(remote.address);
            return await _drop(request);
          }
          await _item(request, session, call, remote);
      }
    } on Object catch (e) {
      // WHY alles fangen: kein Fehler in einem Aufruf darf den Server beenden oder Details
      // nach außen tragen.
      Log.d(_tag, 'Aufruf abgebrochen: $e');
      await _drop(request);
    }
  }

  Future<void> _item(
    HttpRequest request,
    _Session session,
    ItemCall call,
    InternetAddress remote,
  ) => switch (call) {
    ManifestCall(:final String itemId) => _manifest(request, session, itemId, remote),
    ItemStateCall(:final String itemId) => _itemState(request, session, itemId),
    ChunkCall(:final String itemId, :final int index) => _chunk(request, session, itemId, index),
    CommitCall(:final String itemId) => _commit(request, session, itemId),
    CancelCall(:final String itemId) => _cancel(request, session, itemId),
  };

  // --- Schranke 4: Gruppenschlüssel (`hello`) ---

  Future<void> _hello(HttpRequest request, InternetAddress remote) async {
    final Uint8List? body = await _body(request, config.directMaxHelloBytes);
    if (body == null) {
      _fail(remote.address);
      return _drop(request);
    }
    final _OpenedHello? opened = await _openHello(body);
    if (opened == null) {
      // Mit keinem Schlüssel zu öffnen = weder Gruppe noch Freund → Fehlversuch.  Ausnahme:
      // Adressen bekannter Geräte.  WHY: sucht ein eigenes Gerät nach einem Freund, fragt es
      // jede Adresse mit dessen Schlüssel – auch dieses Gerät; gezählt sperrten sich die eigenen
      // Geräte gegenseitig aus (Gegenprüfung F3a).
      if (!await _knownAddress(remote.address)) {
        _fail(remote.address);
      }
      return _drop(request);
    }
    final Map<String, Object?>? json = opened.json;
    final HelloRequest hello;
    try {
      hello = HelloRequest.fromJson(json ?? (throw const FormatException('hello: kein JSON')));
    } on FormatException {
      // Entschlüsselt, aber unbrauchbar = kommt aus der Gruppe bzw. vom Freund → nur trennen.
      return _drop(request);
    }
    // Ab hier kennt der Absender einen gültigen Schlüssel.  Ein `hello` an ein anderes Gerät ist
    // kein Angriff (der Scan fragt jede Adresse nach jedem Gerät) → trennen, aber nicht zählen.
    // WHY Freund nur unter einer seiner Geräte-IDs: sein Schlüssel beweist nur, wer er ist (E6);
    // weitere Geräte nur, wenn sein gekoppeltes Gerät sie signiert gemeldet hat (F4).
    final Peer? peer = switch (opened.friend) {
      final Peer friend =>
        (await peers.friendPeers())
            .where((Peer p) => p.friendId == friend.friendId && p.id == hello.from)
            .firstOrNull,
      null => (await peers.group()).where((Peer p) => p.id == hello.from).firstOrNull,
    };
    if (hello.to != identity.deviceId || hello.from == identity.deviceId || peer == null) {
      return _drop(request);
    }
    // WHY: einen Freund nie über Tailscale (Plan F_freunde E7).
    if (peer.isFriend && policy.kindOf(remote) != AddressKind.lan) {
      return _drop(request);
    }
    final _Session session = _openSession(peer, remote.address);
    await _reply(
      request,
      HttpStatus.ok,
      await sealSigned(
        key: peer.keys.direct,
        aad: Aad.helloOk,
        body: HelloReply(
          from: identity.deviceId,
          to: hello.from,
          nonce: hello.nonce,
          session: session.token,
        ).toJson(),
        signer: identity.keyPair,
      ),
    );
    onHello(peer, remote, hello.port);
  }

  /// Probiert erst den Gruppenschlüssel, dann jeden Freund (Plan F_freunde E6).  `null` = mit
  /// keinem zu öffnen.  WHY so viele Versuche: `hello` nennt seinen Schlüssel nicht (ein Fremder
  /// soll nicht erkennen, ob hier Freunde wohnen); Grenze: `config.maxFriends`.
  /// Die Antwortzeit wächst mit der Zahl der Freunde (ein Versuch je Freund); das verrät höchstens
  /// grob, wie viele es sind – bewusst hingenommen.
  Future<_OpenedHello?> _openHello(Uint8List body) async {
    // WHY Gruppe zuerst und getrennt: so hängt das `hello` eigener Geräte nicht an der
    // Freundesliste (auch nicht, wenn sie unlesbar ist).
    final _OpenedHello? group = await _tryHello(body, identity.keys, null);
    if (group != null) {
      return group;
    }
    for (final Peer friend in await peers.friendships()) {
      final _OpenedHello? opened = await _tryHello(body, friend.keys, friend);
      if (opened != null) {
        return opened;
      }
    }
    return null;
  }

  Future<_OpenedHello?> _tryHello(Uint8List body, GroupKeys keys, Peer? friend) async {
    try {
      return (json: await openJson(key: keys.direct, aad: Aad.hello, sealed: body), friend: friend);
    } on CodecException catch (e) {
      // Entschlüsselt, aber kein JSON: kennt den Schlüssel → nicht als Fehlversuch zählen.
      return e.failure == CodecFailure.undecryptable ? null : (json: null, friend: friend);
    }
  }

  /// Steht [address] bei einem bekannten Gerät oder Freund in den gemerkten Adressen?
  Future<bool> _knownAddress(String address) async {
    final Map<String, Object?>? json = await store.addresses();
    final KnownAddresses known = json == null
        ? KnownAddresses.empty
        : KnownAddresses.fromJson(json);
    return known.devices.values.any(
      (DeviceAddresses d) =>
          d.fixed.contains(address) || d.lan.contains(address) || d.tailnet == address,
    );
  }

  // --- Kopplung mit Freunden (PROTOCOL_FREUNDE.md) ---

  Future<void> _pair(HttpRequest request, PairStep step, InternetAddress remote) async {
    // WHY: außerhalb des Fensters, über Tailscale oder auf einem Weg, der gerade zu ist, gibt es
    // den Pfad nicht.  WHY ohne Fehlversuch: die Suche fragt alle 10 s jede Adresse, auch eigene
    // Geräte mit geschlossenem Fenster; gezählt sperrten die sich gegenseitig.
    if (!pairing.isOpen || policy.kindOf(remote) != AddressKind.lan || _closedFor(remote.address)) {
      return _drop(request);
    }
    final Uint8List? body = await _body(request, config.pairMaxBytes);
    if (body == null) {
      _fail(remote.address);
      return _drop(request);
    }
    switch (await pairing.answer(step, body, remote.address)) {
      case PairReply(body: final Uint8List reply):
        await _reply(request, HttpStatus.ok, reply);
      case PairRefused():
        await _drop(request);
      case PairRejected():
        _fail(remote.address);
        await _drop(request);
    }
  }

  // --- Schranke 5: Session ---

  bool _expired(_Session session, DateTime now) =>
      now.difference(session.lastActive) > config.directSessionIdle;

  /// Wer zuerst weichen muss: Sessions von Freunden, dann Sessions ohne angenommenes Manifest,
  /// darunter die ältesten.  WHY: wer ein echtes `hello` nur mitgeschnitten hat und wiederholt,
  /// kann die Antwort nicht lesen und kommt nie zu einem Manifest – seine Sessions verdrängen so
  /// nur einander, nie eine laufende Übertragung.  WHY Freunde zuerst: ein Freund darf eigene
  /// Geräte nicht verdrängen (Fable F5).
  static int _evictionOrder(_Session a, _Session b) =>
      switch ((a.peer.isFriend == b.peer.isFriend, a.items.isEmpty == b.items.isEmpty)) {
        (false, _) => a.peer.isFriend ? -1 : 1,
        (true, true) => a.lastActive.compareTo(b.lastActive),
        (true, false) => a.items.isEmpty ? -1 : 1,
      };

  _Session _openSession(Peer peer, String address) {
    final DateTime now = clock();
    _sessions.removeWhere((String _, _Session s) => _expired(s, now));
    // Verdrängen: erst beim selben Gerät (Freund: derselben Freundschaft) unter derselben
    // Adresse, dann insgesamt.  WHY in dieser Reihenfolge: ein fremder Absender (andere Adresse,
    // z. B. ein wiederholtes mitgeschnittenes `hello`) verdrängt so keine laufende Übertragung,
    // solange insgesamt Platz ist.  WHY Freundschaft statt Gerät: ein Freund hätte sonst mit
    // gemeldeten Geräten mehr Sessions; insgesamt weichen seine zuerst (Fable F5, Nacharbeit 6).
    void evictOldest(Iterable<_Session> candidates, int limit) {
      final List<_Session> sorted = candidates.toList()..sort(_evictionOrder);
      sorted
          .take(max(0, sorted.length - limit + 1))
          .forEach((_Session s) => _sessions.remove(s.token));
    }

    bool same(_Session s) => switch (peer.friendId) {
      null => s.peer.friendId == null && s.from == peer.id && s.address == address,
      final String friendId => s.peer.friendId == friendId && s.address == address,
    };
    evictOldest(_sessions.values.where(same), config.directSessionsPerPeer);
    evictOldest(_sessions.values, config.directMaxSessions);
    final _Session session = _Session(
      hexEncode(randomBytes(DirectWire.sessionBytes)),
      peer,
      address,
      now,
    );
    return _sessions[session.token] = session;
  }

  /// Gültig nur: bekannt, nicht abgelaufen, von der Adresse des `hello` (PROTOCOL §6 Regel 3).
  _Session? _sessionOf(HttpRequest request, String address) {
    final _Session? session = _sessions[request.headers.value(DirectWire.sessionHeader)];
    final DateTime now = clock();
    if (session == null || session.address != address) {
      return null;
    }
    if (_expired(session, now)) {
      _sessions.remove(session.token);
      return null;
    }
    session.lastActive = now;
    return session;
  }

  /// Beendet die Session und trennt.  Für alles, was ein ehrlicher Sender nie schickt.
  Future<void> _end(HttpRequest request, _Session session, String reason) {
    Log.d(_tag, 'Session von ${session.from} beendet: $reason');
    _sessions.remove(session.token);
    return _drop(request);
  }

  // --- Schranke 6: Manifest zuerst (PROTOCOL §6 Regel 4) ---

  Future<void> _manifest(
    HttpRequest request,
    _Session session,
    String itemId,
    InternetAddress remote,
  ) async {
    if (_closedFor(remote.address) && !_receiving.containsKey(itemId)) {
      return _end(request, session, 'Port zu: kein neues Element');
    }
    final Uint8List? body = await _body(request, config.maxMetaBytes);
    if (body == null) {
      return _end(request, session, 'Manifest zu groß oder unvollständig');
    }
    final SignedEnvelope envelope;
    final Manifest manifest;
    try {
      envelope = await openSigned(
        key: session.peer.keys.meta,
        aad: Aad.manifest(itemId),
        sealed: body,
      );
      manifest = Manifest.fromJson(envelope.body);
    } on CodecException {
      return _end(request, session, 'Manifest nicht lesbar');
    } on FormatException {
      return _end(request, session, 'Manifest ungültig');
    }
    // Vertrauen jetzt neu lesen: der Absender kann seit dem `hello` gesperrt oder entfernt sein.
    final Uint8List? senderKey = await _stillTrusted(session);
    final bool genuine =
        manifest.itemId == itemId &&
        manifest.sender == session.from &&
        manifest.recipients.contains(identity.deviceId) &&
        senderKey != null &&
        await envelope.isSignedBy(senderKey);
    // WHY: ein Freund sendet nur gezielt an genau dieses Gerät, nie „an alle“ (E9).
    final bool allowed = !session.peer.isFriend || manifest.isTargeted;
    if (!genuine || !allowed) {
      return _end(request, session, 'Manifest passt nicht zu Session, Signatur oder Freund');
    }
    if (await _declined(itemId, session) case final Uint8List decline) {
      return _reply(request, HttpStatus.gone, decline);
    }
    final Map<String, DateTime?> seen = await store.seen();
    final ReceiveConditions now = conditions();
    final IncomingVerdict verdict = incomingVerdict(
      manifest,
      inbox: await store.inboxEntry(itemId),
      seen: seen.containsKey(itemId),
      received: seen[itemId] != null,
      localNow: clock(),
      foreground: now.foreground,
      askAbove: now.askAbove,
      via: policy.kindOf(remote),
    );
    final bool accepted = session.peer.isFriend
        ? await _acceptFromFriend(manifest, verdict, session, now.friendMaxBytes)
        : switch (verdict) {
            IncomingVerdict.load => await inbox.open(manifest, direct: true) != null,
            // Schon vollständig da → `commit` liefert die Bestätigung noch einmal.
            IncomingVerdict.done => true,
            IncomingVerdict.offer || IncomingVerdict.ignore => false,
          };
    if (!accepted) {
      return _reply(request, HttpStatus.conflict);
    }
    session.items[itemId] = manifest;
    await _reply(request, HttpStatus.noContent);
  }

  Future<void> _itemState(HttpRequest request, _Session session, String itemId) async {
    final Manifest? manifest = session.items[itemId];
    if (manifest == null || !_hasNoBody(request)) {
      return _end(request, session, 'Stand ohne Manifest oder mit Körper');
    }
    final InboxEntry? entry = await store.inboxEntry(itemId);
    final bool receivedBefore = await inbox.receivedAt(itemId) != null;
    final Iterable<int> chunks = switch (entry) {
      final InboxEntry e => e.doneChunks,
      // Kein Eingang mehr, aber empfangen → schon gespeichert und entfernt: alles vorhanden.
      null when receivedBefore => Iterable<int>.generate(manifest.chunkCount),
      null => const <int>[],
    };
    await _reply(request, HttpStatus.ok, ItemStateBody.encode(chunks));
  }

  // --- Schranke 7: Chunk (PROTOCOL §6 Regel 5) ---

  Future<void> _chunk(HttpRequest request, _Session session, String itemId, int index) async {
    final Manifest? manifest = session.items[itemId];
    if (manifest == null || index >= manifest.chunkCount) {
      return _end(request, session, 'Chunk ohne Manifest oder außerhalb');
    }
    // WHY genaue Länge statt Obergrenze: sie steht durch das Manifest fest; alles andere ist falsch.
    final int length = sealedChunkLength(manifest, index);
    if (request.contentLength != length) {
      return _end(request, session, 'Chunk $index hat die falsche Länge');
    }
    // WHY auch hier: ein entfernter Freund (gesperrtes Gerät) lädt sonst ein begonnenes Element
    // weiter hoch; die Daten lägen bis zum Verfall auf dem Gerät (Fable F6).
    if (await _stillTrusted(session) == null) {
      _stopReceiving(itemId)?.abort();
      if (session.peer.isFriend) {
        await inbox.drop(itemId, HistoryOutcome.removed);
      }
      return _end(request, session, 'Absender nicht mehr vertraut');
    }
    final _Receiving receiving = await _startReceiving(manifest, session);
    final Uint8List? body = await _body(request, length, onBytes: receiving.ticket.add);
    if (body == null) {
      _stopReceiving(itemId)?.abort();
      return _end(request, session, 'Chunk $index abgebrochen');
    }
    receiving.touch();
    switch (await inbox.addChunk(itemId, index, body, direct: true, time: receiving.ticket.time)) {
      case ChunkResult.stored:
        await _reply(request, HttpStatus.noContent);
      case ChunkResult.bad:
        _stopReceiving(itemId)?.abort();
        // WHY das Element behalten: wer nur die Session kennt (Mitleser), kann so die Zustellung
        // nur stören, nicht verhindern – der Sender wechselt den Weg, gute Chunks bleiben.
        await _end(request, session, 'Chunk $index nicht echt');
      case ChunkResult.notOpen:
        _stopReceiving(itemId)?.abort();
        if (await _declined(itemId, session) case final Uint8List decline) {
          return _reply(request, HttpStatus.gone, decline);
        }
        await _reply(request, HttpStatus.conflict);
    }
  }

  /// Hat der Nutzer abgebrochen, die Absage für den Sender (PROTOCOL §6 „Abbrechen").
  /// WHY nur an den Absender des Eingangs: sonst erführe ein Freund über eine fremde ID, ob dieses
  /// Gerät sie abgesagt hat.
  Future<Uint8List?> _declined(String itemId, _Session session) async {
    final InboxEntry? entry = await store.inboxEntry(itemId);
    return entry != null && entry.status == InboxStatus.declined && _belongs(entry, session)
        ? await inbox.sealDecline(itemId, session.peer.keys)
        : null;
  }

  /// Gehört [entry] zum Gegenüber von [session] (Absender und Freundschaft)?  WHY Freundschaft
  /// mit: ein Freund kann die ID eines anderen als sein Gerät melden und so dessen Element
  /// abbrechen oder dessen Absage lesen (Gegenprüfung Nacharbeit 3).
  static bool _belongs(InboxEntry entry, _Session session) =>
      entry.manifest.sender == session.from && entry.friendId == session.peer.friendId;

  /// Freunde, für die gerade ein Manifest geprüft wird.  WHY ohne `await` dazwischen geprüft und
  /// eingetragen: zwei gleichzeitige Manifeste desselben Freundes kämen sonst beide durch (E10).
  final Set<String> _friendOpening = <String>{};

  /// Annahme vom Freund (E10): höchstens 1 offenes Element je Freund; „schon da“ nur für einen
  /// Eingang genau dieses Freundes.  WHY: die ID allein beweist nichts – sonst bekäme ein Freund
  /// eine signierte Bestätigung für ein Element der Gruppe mit derselben ID.
  Future<bool> _acceptFromFriend(
    Manifest manifest,
    IncomingVerdict verdict,
    _Session session,
    int maxBytes,
  ) async {
    final String friendId = session.peer.friendId!;
    if (!_friendOpening.add(friendId)) {
      return false;
    }
    try {
      // WHY über die beim Annehmen gespeicherte Freundschaft, nicht über die Geräteliste: sonst
      // umginge der Freund die Grenze, indem er ein Gerät aus seiner Liste nimmt (Fund 4).
      bool ours(InboxEntry e) => e.friendId == friendId;
      final List<InboxEntry> inbox = await store.inbox();
      final InboxEntry? own = inbox
          .where((InboxEntry e) => e.itemId == manifest.itemId)
          .firstOrNull;
      if (verdict == IncomingVerdict.done) {
        // Kein Eingang mehr (schon gespeichert) → 409; der Sender behält es bis zur Frist.
        return own != null && _belongs(own, session);
      }
      if (verdict != IncomingVerdict.load || manifest.size > maxBytes) {
        return false;
      }
      final Iterable<InboxEntry> others = inbox.where(
        (InboxEntry e) => ours(e) && e.itemId != manifest.itemId,
      );
      // Fertig empfangen und nicht abgeholt = offen; ein abgerissener Rest weicht dem neuen
      // Element (der Freund hat aufgegeben, sonst bliebe er bis zu 24 h gesperrt).
      // WHY laufende Übertragung nicht verwerfen: zwei Geräte des Freundes senden zugleich, das
      // zweite riss das erste sonst ab (Fund 3).
      if (others.any(
        (InboxEntry e) =>
            e.status == InboxStatus.received ||
            e.status == InboxStatus.acked ||
            _receiving.containsKey(e.itemId),
      )) {
        return false;
      }
      for (final InboxEntry stale in others.where(
        (InboxEntry e) => e.status == InboxStatus.offered || e.status == InboxStatus.downloading,
      )) {
        await this.inbox.drop(stale.itemId, HistoryOutcome.removed);
        // WHY: die Session des verworfenen Elements zählte sonst weiter als „mit Element“ und
        // würde nie vor anderen verdrängt (Fable F5).
        for (final _Session s in _sessions.values) {
          s.items.remove(stale.itemId);
        }
      }
      return await this.inbox.open(manifest, direct: true, friendId: friendId) != null;
    } finally {
      _friendOpening.remove(friendId);
    }
  }

  /// Öffentlicher Schlüssel des Absenders, wenn er noch so vertraut ist wie beim `hello`
  /// (gleiche Art, gleicher Schlüssel); sonst `null`.
  Future<Uint8List?> _stillTrusted(_Session session) async {
    final Peer? now = await peers.find(session.from, session.peer.friendId);
    final bool same = now != null && constantTimeEquals(now.keys.direct, session.peer.keys.direct);
    return same ? now.device.publicKey : null;
  }

  /// Geräteliste vom gekoppelten Gerät eines Freundes (PROTOCOL_FREUNDE §4).  Nur von ihm selbst,
  /// nur mit seiner Signatur, nur neuer als die gespeicherte.  WHY Zeitpunkt: ein entferntes Gerät
  /// des Freundes kennt den Schlüssel und könnte eine alte Liste mit sich selbst wieder einspielen.
  Future<void> _friendDevices(HttpRequest request, _Session session) async {
    final String? friendId = session.peer.friendId;
    final Uint8List? body = await _body(request, config.maxMetaBytes);
    if (friendId == null || friendId != session.from || body == null) {
      return _end(request, session, 'Geräteliste nicht erlaubt');
    }
    final FriendDeviceList list;
    try {
      final SignedEnvelope envelope = await openSigned(
        key: session.peer.keys.meta,
        aad: Aad.friendDevices(session.from),
        sealed: body,
      );
      list = FriendDeviceList.fromJson(envelope.body);
      final Uint8List? key = await _stillTrusted(session);
      if (key == null ||
          list.from != session.from ||
          list.to != identity.deviceId ||
          !await envelope.isSignedBy(key)) {
        throw const FormatException('Geräteliste gehört nicht zu diesem Freund');
      }
    } on CodecException catch (e) {
      return _end(request, session, 'Geräteliste unlesbar: ${e.message}');
    } on FormatException catch (e) {
      return _end(request, session, 'Geräteliste ungültig: ${e.message}');
    }
    // WHY filtern: ein Freund darf weder eigene Geräte noch dieses Gerät als seine ausgeben.
    final bool taken = await peers.friends.setDevices(
      friendId,
      list.devices,
      list.at,
      excluded: <String>{identity.deviceId, ...?(await store.trust())?.devices.keys},
    );
    // 409 = nicht neuer als die gespeicherte; der Sender behandelt es wie „liegt vor“.
    await _reply(request, taken ? HttpStatus.noContent : HttpStatus.conflict);
  }

  /// Absender bricht ab: nur mit seiner Signatur, nur für ein Element dieser Session.
  /// WHY Signatur trotz Session: die Session-Kennung reist im Klartext (s. [SenderCancel]).
  Future<void> _cancel(HttpRequest request, _Session session, String itemId) async {
    // WHY Eingang als zweite Quelle: der Sender meldet den Abbruch auch außerhalb einer
    // Übertragung (neue Session, PROTOCOL §6); dann kennt nur der Eingang das Manifest.
    final InboxEntry? entry = await store.inboxEntry(itemId);
    final Manifest? manifest =
        session.items[itemId] ??
        (entry != null && _belongs(entry, session) ? entry.manifest : null);
    final Uint8List? body = await _body(request, config.maxMetaBytes);
    if (body == null) {
      return _end(request, session, 'Abbruch zu groß');
    }
    if (manifest == null) {
      // Nichts (mehr) da, nichts abzubrechen.
      return _reply(request, HttpStatus.noContent);
    }
    final bool genuine;
    try {
      final SignedEnvelope envelope = await openSigned(
        key: session.peer.keys.meta,
        aad: Aad.cancel(itemId),
        sealed: body,
      );
      final SenderCancel cancel = SenderCancel.fromJson(envelope.body);
      final Uint8List? senderKey = await _stillTrusted(session);
      genuine =
          cancel.itemId == itemId &&
          cancel.sender == session.from &&
          manifest.sender == session.from &&
          senderKey != null &&
          await envelope.isSignedBy(senderKey);
    } on CodecException {
      return _end(request, session, 'Abbruch nicht lesbar');
    } on FormatException {
      return _end(request, session, 'Abbruch ungültig');
    }
    if (!genuine) {
      return _end(request, session, 'Abbruch passt nicht zu Session oder Signatur');
    }
    _stopReceiving(itemId)?.abort();
    session.items.remove(itemId);
    await inbox.drop(itemId, HistoryOutcome.cancelledByPeer);
    await _reply(request, HttpStatus.noContent);
  }

  /// Erster Chunk eines Elements beginnt die Anzeige; schon vorhandene Chunks zählen mit.
  Future<_Receiving> _startReceiving(Manifest manifest, _Session session) async {
    final String id = manifest.itemId;
    final _Receiving? running = _receiving[id];
    if (running != null) {
      return running;
    }
    final Set<int> done = (await store.inboxEntry(id))?.doneChunks ?? const <int>{};
    // Zwei Chunks desselben Elements können sich hier überholen → nochmals nachsehen.
    return _receiving[id] ??= _Receiving(
      transfers.begin(
        itemId: id,
        direction: TransferDirection.receive,
        // WHY Adresse der Session: über sie läuft die Übertragung; beim `hello` zugelassen.
        way: wayOfAddress(
          policy.kindOfText(session.address) ??
              (throw StateError('Session-Adresse ${session.address} nicht zugelassen')),
        ),
        total: sealedTotal(manifest),
        alreadyDone: done
            .map((int i) => sealedChunkLength(manifest, i))
            .fold(0, (int a, int b) => a + b),
      ),
      () => _stopReceiving(id)?.abort(),
    );
  }

  TransferTicket? _stopReceiving(String id) {
    final _Receiving? receiving = _receiving.remove(id);
    receiving?.stop();
    return receiving?.ticket;
  }

  Future<void> _commit(HttpRequest request, _Session session, String itemId) async {
    if (!session.items.containsKey(itemId) || !_hasNoBody(request)) {
      return _end(request, session, 'commit ohne Manifest oder mit Körper');
    }
    // WHY erneut: ein inzwischen entfernter Freund (gesperrtes Gerät) bekommt keine Bestätigung.
    if (await _stillTrusted(session) == null) {
      return _end(request, session, 'Absender nicht mehr vertraut');
    }
    // Ohne laufende Anzeige (alle Chunks waren schon da) gibt es keine Dauer.
    final TransferTicket? ticket = _stopReceiving(itemId);
    final DateTime? receivedAt;
    try {
      receivedAt = switch (await inbox.finish(itemId, ticket: ticket)) {
        FinishResult.received => await inbox.receivedAt(itemId),
        FinishResult.rejected || FinishResult.incomplete => null,
      };
    } finally {
      // Nach `end` (in `finish`) ohne Wirkung; sonst verschwindet die Anzeige.
      ticket?.abort();
    }
    if (receivedAt == null) {
      return _reply(request, HttpStatus.conflict);
    }
    final Uint8List ack = await inbox.sealAck(itemId, receivedAt, session.peer.keys);
    // Weiter wie beim Empfang über WebDAV (PLAN D11/D12): abschließen, Plattform benachrichtigen.
    await inbox.markAcked(itemId);
    await _reply(request, HttpStatus.ok, ack);
  }
}
