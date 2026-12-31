// WHAT: SyncEngine: liest den Zustand, lässt `decide` entscheiden, führt aus, liest neu (PLAN §4).
// WHY: diese Schleife: nach jedem Schritt gilt der echte Zustand, nicht eine Annahme darüber.  Diese Datei entscheidet nichts – jede Regel steht in `decide.dart`.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/device_registry.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/actions.dart';
import 'package:simpleshare/core/sync/chunk_source.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/enqueue.dart' as enqueue;
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/inbox.dart';
import 'package:simpleshare/core/sync/progress.dart';
import 'package:simpleshare/core/sync/snapshot.dart';
import 'package:simpleshare/core/webdav/client.dart';

const String _tag = 'sync';

/// Warum ein Lauf endete.
enum SyncStop {
  /// Nichts mehr zu tun.
  done,

  /// WebDAV nicht erreichbar → später erneut.  Direkt Sendbares wurde trotzdem gesendet.
  network,

  /// Benutzer oder App-Passwort falsch.
  auth,

  /// Server meldet eine Störung (5xx) oder antwortet unbrauchbar.
  server,

  /// Gerät nicht eingerichtet oder Gruppe fehlt auf dem Server.
  notSetUp,

  /// Sicherheitsgrenze für Runden erreicht (Programmfehler; siehe Log).
  roundLimit,
}

class SyncReport {
  const SyncReport({
    required this.stop,
    required this.rounds,
    required this.actions,
    this.nextExpiry,
  });

  final SyncStop stop;
  final int rounds;
  final int actions;

  /// Dann erneut laufen, damit ein eigenes Element pünktlich verfällt ([nextExpiry] in decide).
  /// Nur bei einem vollständigen Lauf gesetzt; sonst kommt ohnehin bald der nächste.
  final DateTime? nextExpiry;
}

/// Einzelnes Element kann gerade nicht bearbeitet werden → in diesem Lauf überspringen.
class _Skip implements Exception {
  const _Skip(this.reason);

  final String reason;
}

/// Nutzer hat ein eigenes Element abgebrochen, während es übertragen wurde.
/// WHY kein `_Skip`: das Element soll in DIESEM Lauf noch abgeschlossen werden.
class _Cancelled implements Exception {
  const _Cancelled();
}

/// Ein laufender WebDAV-Upload hält an, weil der Direktweg jetzt alle erreicht (PLAN D38).
/// WHY kein `_Skip`: im selben Lauf geht es direkt weiter.
class _SwitchedToDirect implements Exception {
  const _SwitchedToDirect();
}

/// Prüft während einer Übertragung regelmäßig, ob ein schnellerer Weg da ist.
/// [switching] gilt ab dem ersten positiven Ergebnis; der Sender fragt es an jeder Chunk-Grenze.
/// WHY jede Prüfung neu: zwischen Prüfung und Chunk-Grenze kann der Weg wieder wegfallen
/// (ein WebDAV-Chunk darf länger dauern, als ein Weg als erreichbar gilt).
class _UpgradeWatch {
  _UpgradeWatch(Duration every, this._check, this._active) {
    _timer = Timer.periodic(every, (_) => unawaited(tick()));
    _active.add(this);
  }

  final Future<bool> Function() _check;
  final Set<_UpgradeWatch> _active;
  late final Timer _timer;
  Future<void>? _running;
  bool _stopped = false;
  bool switching = false;

  /// Eine Prüfung; läuft schon eine, wird auf sie gewartet.
  Future<void> tick() => _running ??= _tickOnce().whenComplete(() {
    _running = null;
  });

  Future<void> _tickOnce() async {
    if (_stopped) {
      return;
    }
    try {
      final bool faster = await _check();
      // WHY: ein Ergebnis nach `stop` gehört zu einer beendeten Übertragung.
      if (!_stopped) {
        switching = faster;
      }
    } on Object catch (e) {
      Log.d(_tag, 'Prüfung auf schnelleren Weg gescheitert: $e');
    }
  }

  void stop() {
    _stopped = true;
    _timer.cancel();
    _active.remove(this);
  }
}

/// Zustand eines Laufs (lebt nur von `run` bis zu dessen Ende).
class _Run {
  _Run({
    required this.foreground,
    required this.askAbove,
    required this.webdavMax,
    required this.ttls,
  });

  /// Bedingungen dieses Laufs (für Zwischen-Entscheidungen wie den Wegwechsel).
  final bool foreground;
  final int? askAbove;
  final int webdavMax;

  /// Fristen neuer Elemente; werden beim Vorbereiten ins Manifest geschrieben.
  final SendTtls ttls;

  Map<String, DateTime?>? items;
  bool devicesChecked = false;
  final Set<String> fresh = <String>{};
  final Set<String> skipped = <String>{};
  final Set<String> rejectedAcks = <String>{};

  /// WebDAV hat in diesem Lauf nicht geantwortet → nur noch Schritte ohne Server.
  bool serverDown = false;
  final Set<DirectFailure> directFailed = <DirectFailure>{};
  final Set<DirectRefusal> directRefused = <DirectRefusal>{};
  final Set<CancelNotice> cancelNotified = <CancelNotice>{};

  /// Wiederholungsrunden je Empfänger und die Wege, die dabei neu zu prüfen sind.
  final Map<DirectTarget, int> directRetries = <DirectTarget, int>{};
  final Map<DirectTarget, Set<DirectRoute>> failedRoutes = <DirectTarget, Set<DirectRoute>>{};

  /// Empfänger, für die in diesem Lauf nach oben gewechselt wurde, und davon die, bei denen der
  /// neue Weg danach scheiterte (s. `SyncSnapshot.upgradeFailed`).
  final Set<DirectTarget> upgraded = <DirectTarget>{};
  final Set<DirectTarget> upgradeFailed = <DirectTarget>{};
}

/// Entschlüsselte Manifest-Hülle, damit nicht jeder Abruf das Manifest neu lädt.
class _CachedEnvelope {
  const _CachedEnvelope(this.fingerprint, this.envelope, this.failure);

  final String fingerprint;
  final SignedEnvelope? envelope;
  final CodecFailure? failure;
}

typedef _Verified = ({ManifestStatus status, Manifest? manifest, String? claimedSender});

const _Verified _manifestMissing = (
  status: ManifestStatus.missing,
  manifest: null,
  claimedSender: null,
);

/// Der Direktweg aus Sicht des Senders: wer überträgt, und woher die Erreichbarkeit kommt.
typedef DirectPath = ({DirectClient client, RouteFacts facts});

class SyncEngine {
  SyncEngine({
    required this.identity,
    required this.store,
    required this.dav,
    required this.peers,
    DeviceRegistry? devices,
    this.direct,
    this.clock = systemClock,
    this.chunkBytes = config.chunkBytes,
    this.pause = Future<void>.delayed,
    this.upgradeEvery = config.routeUpgradeCheck,
  }) : devices = devices ?? DeviceRegistry(dav: dav, store: store, identity: identity);

  final Identity identity;
  final LocalStore store;
  final ServerFiles dav;

  /// Eigene Geräte und Freunde mit ihren Schlüsseln (PLAN D45).
  final Peers peers;
  final DeviceRegistry devices;

  /// `null` = dieses Gerät sendet nie direkt; alles läuft über WebDAV.
  final DirectPath? direct;
  final Clock clock;

  /// Chunk-Größe für NEUE ausgehende Elemente.  Nur Tests übergeben einen kleineren Wert;
  /// Empfänger richten sich nach dem Manifest.
  final int chunkBytes;

  /// Wartet die Pause einer Wiederholungsrunde.  Nur Tests übergeben eine, die nicht wartet.
  final Future<void> Function(Duration) pause;

  /// Takt der Prüfung auf einen schnelleren Weg ([config.routeUpgradeCheck]).
  final Duration upgradeEvery;

  final Set<_UpgradeWatch> _watches = <_UpgradeWatch>{};

  /// Prüft sofort bei jeder laufenden Übertragung, ob ein schnellerer Weg da ist.
  /// WHY: Tests lösen die Prüfung so aus, statt echte Zeit abzuwarten (nur für Tests).
  Future<void> checkUpgradesNow() =>
      Future.wait(_watches.toList().map((_UpgradeWatch w) => w.tick()));

  final StreamController<SyncEvent> _events = StreamController<SyncEvent>.broadcast();

  /// Wissen über Elemente auf dem Server.  Lebt so lange wie die Engine (nicht auf Platte).
  /// WHY: bei Abruf alle 5 s soll nicht jedes Element jedes Mal neu gelesen werden.
  final Map<String, RemoteItem> _details = <String, RemoteItem>{};
  final Map<String, _CachedEnvelope> _envelopes = <String, _CachedEnvelope>{};
  Duration _serverOffset = Duration.zero;
  Future<void> _tail = Future<void>.value();

  /// Eingänge.  Auch der Direkt-Server schreibt hier hinein (ein Zustand, ein Ereignis-Strom).
  late final Inbox inbox = Inbox(identity: identity, store: store, clock: clock, emit: _emit);

  String get _self => identity.deviceId;

  Stream<SyncEvent> get events => _events.stream;

  /// Stand der Geräteliste aus dem letzten Lauf (für „zulassen?" und die Geräte-Ansicht).
  DeviceView? lastDeviceView;

  /// Fortschritt laufender Übertragungen (beide Richtungen, alle Wege).
  late final TransferMonitor transfers = TransferMonitor(clock: clock);

  /// Eigene Elemente, die auf „trotzdem senden" warten (PLAN D9) → Weg.  Stand des letzten Lauf.
  Map<String, HeldWay> lastHeld = const <String, HeldWay>{};

  /// Nutzer hat „trotzdem senden" gewählt (PLAN D9).
  Future<void> approveLarge(String itemId) =>
      _serialized(() => _outboxLocked(() => enqueue.approveLarge(store, itemId)));

  /// Eigene Elemente, deren laufende Übertragung beim nächsten Chunk enden soll.
  final Set<String> _interrupted = <String>{};

  /// Nutzer hat bei einem eigenen Element „X" getippt.  Wirkt sofort, auch mitten im Lauf.
  /// WHY nicht über `_serialized`: das wartete, bis die laufende Übertragung fertig ist.
  /// Entschieden wird trotzdem in `decide` (aus `cancelled` im gespeicherten Stand); die
  /// Unterbrechung lässt die Übertragung nur früher enden.  Stand zuerst, dann unterbrechen.
  Future<void> cancelOutbox(String itemId) async {
    if (await _outboxLocked(() => enqueue.cancel(store, itemId))) {
      _interrupted.add(itemId);
    }
  }

  Future<void> _outboxTail = Future<void>.value();

  /// Schützt Lesen+Schreiben von `meta.json` beim Abbrechen gegen das Entfernen beim Abschluss.
  /// WHY: sonst könnte ein Abbruch nach dem Entfernen einen verwaisten Eintrag neu anlegen.
  Future<T> _outboxLocked<T>(Future<T> Function() body) {
    final Future<T> result = _outboxTail.then((_) => body());
    _outboxTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Nutzer hat bei einem unfertigen Eingang „X" getippt (PROTOCOL §5 „Abbrechen").
  /// Laufende Übertragungen enden am nächsten Chunk (die Inbox nimmt keinen mehr an).
  Future<bool> declineIncoming(String itemId) => inbox.decline(itemId);

  void _checkInterrupt(String id) {
    if (_interrupted.contains(id)) {
      throw const _Cancelled();
    }
  }

  Future<void> dispose() async {
    await _events.close();
    await transfers.dispose();
  }

  /// Ein Sync-Lauf: abrufen, senden, empfangen, aufräumen.
  /// [fullCheck] = Tagescheck (PLAN D18): alles neu lesen statt dem Zwischenspeicher zu trauen.
  Future<SyncReport> run({
    required bool foreground,
    required int? askAbove,
    required int webdavMax,
    required SendTtls ttls,
    bool fullCheck = false,
  }) => _serialized(
    () => _run(
      foreground: foreground,
      askAbove: askAbove,
      webdavMax: webdavMax,
      ttls: ttls,
      fullCheck: fullCheck,
    ),
  );

  /// Nutzer hat bei einem angebotenen Element „Herunterladen" getippt.
  Future<void> requestDownload(String itemId) => inbox.requestDownload(itemId);

  /// Die Plattform hat ein empfangenes Element gespeichert oder kopiert → lokale Kopie löschen.
  Future<void> consume(String itemId) => inbox.consume(itemId);

  Future<void> approveDevice(DeviceRecord shown) => _serialized(() => devices.approve(shown));

  Future<void> blockDevice(String deviceId) => _serialized(() => devices.block(deviceId));

  /// Führt [body] erst aus, wenn alle früheren Aufrufe fertig sind.
  /// WHY: zwei Läufe gleichzeitig würden dieselben Dateien und Zustände ändern.
  Future<T> _serialized<T>(Future<T> Function() body) {
    final Future<T> result = _tail.then((_) => body());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  DateTime _serverNow() => clock().add(_serverOffset);

  void _noteServerTime(DateTime serverTime) => _serverOffset = serverTime.difference(clock());

  /// Neu wartende Elemente melden (einmal je Element, nicht in jeder Runde).
  void _noteHeld(Map<String, HeldWay> held) {
    held.entries
        .where((MapEntry<String, HeldWay> e) => !lastHeld.containsKey(e.key))
        .map((MapEntry<String, HeldWay> e) => OutboxHeld(e.key, e.value))
        .forEach(_emit);
    lastHeld = held;
  }

  void _emit(SyncEvent event) {
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  Future<TrustState> _trust() async =>
      await store.trust() ?? (throw const GroupMissingException('Gerät ist nicht eingerichtet'));

  // --- Lauf ---

  Future<SyncReport> _run({
    required bool foreground,
    required int? askAbove,
    required int webdavMax,
    required SendTtls ttls,
    required bool fullCheck,
  }) async {
    if (fullCheck) {
      _details.clear();
      _envelopes.clear();
    }
    final _Run run = _Run(
      foreground: foreground,
      askAbove: askAbove,
      webdavMax: webdavMax,
      ttls: ttls,
    );
    int executed = 0;
    for (int round = 0; round < config.maxSyncRounds; round++) {
      final List<SyncAction> actions;
      final SyncSnapshot snapshot;
      try {
        snapshot = await _snapshot(
          run,
          foreground: foreground,
          askAbove: askAbove,
          webdavMax: webdavMax,
        );
        actions = decide(snapshot);
        _noteHeld(heldForSize(snapshot));
      } on GroupMissingException {
        return SyncReport(stop: SyncStop.notSetUp, rounds: round, actions: executed);
      }
      if (actions.isEmpty) {
        return SyncReport(
          stop: run.serverDown ? SyncStop.network : SyncStop.done,
          rounds: round,
          actions: executed,
          nextExpiry: nextExpiry(snapshot),
        );
      }
      for (final SyncAction action in actions) {
        final SyncStop? stop = await _guarded(action, run);
        if (stop != null) {
          Log.d(_tag, 'Lauf endet bei $action: ${stop.name}');
          return SyncReport(stop: stop, rounds: round + 1, actions: executed);
        }
        if (run.serverDown) {
          // Die übrigen Schritte dieser Runde wurden mit Server entschieden → neu entscheiden.
          break;
        }
        executed++;
      }
    }
    Log.d(_tag, 'Rundengrenze erreicht – decide liefert immer wieder Schritte');
    return SyncReport(stop: SyncStop.roundLimit, rounds: config.maxSyncRounds, actions: executed);
  }

  Future<SyncSnapshot> _snapshot(
    _Run run, {
    required bool foreground,
    required int? askAbove,
    required int webdavMax,
  }) async {
    final TrustState trust = await _trust();
    final Map<String, DateTime?>? items = run.items;
    final Map<String, DateTime?> seen = await store.seen();
    final Set<String> interruptedBefore = Set<String>.of(_interrupted);
    final List<OutboxEntry> outbox = await store.outbox();
    // WHY hier aufräumen: eine Unterbrechung gilt nur, solange der gespeicherte Stand
    // „abgebrochen" sagt (fertig, entfernt oder von einem anderen Schreiber überschrieben →
    // sonst bräche jede künftige Übertragung dieses Elements sofort ab).
    // WHY nur, was schon VOR dem Lesen unterbrochen war: `cancelOutbox` speichert und
    // unterbricht, während `store.outbox()` noch liest → ein frischer Eintrag fehlt dort evtl.
    final Set<String> cancelled = outbox
        .where((OutboxEntry e) => e.meta.cancelled)
        .map((OutboxEntry e) => e.meta.id)
        .toSet();
    _interrupted.removeWhere(
      (String id) => interruptedBefore.contains(id) && !cancelled.contains(id),
    );
    return SyncSnapshot(
      localNow: clock(),
      serverNow: _serverNow(),
      selfId: _self,
      trustedIds: trust.devices.keys.toSet(),
      friendIds: await peers.friendIds(),
      friendships: (await peers.friendships()).map((Peer p) => p.id).toSet(),
      remoteItems: items == null ? null : Map<String, DateTime?>.of(items),
      devicesChecked: run.devicesChecked,
      details: Map<String, RemoteItem>.of(_details),
      freshDetails: Set<String>.of(run.fresh),
      outbox: outbox,
      inbox: await store.inbox(),
      seen: seen.keys.toSet(),
      received: <String, DateTime>{
        for (final MapEntry<String, DateTime?> e in seen.entries) e.key: ?e.value,
      },
      serverReachable: !run.serverDown,
      routes: direct?.facts.routes() ?? const <String, List<DirectRoute>>{},
      directFailed: Set<DirectFailure>.of(run.directFailed),
      directRefused: Set<DirectRefusal>.of(run.directRefused),
      directRetries: Map<DirectTarget, int>.of(run.directRetries),
      upgradeFailed: Set<DirectTarget>.of(run.upgradeFailed),
      cancelNotified: Set<CancelNotice>.of(run.cancelNotified),
      skipped: Set<String>.of(run.skipped),
      rejectedAcks: Set<String>.of(run.rejectedAcks),
      foreground: foreground,
      askAbove: askAbove,
      webdavMax: webdavMax,
      uploadWait: run.ttls.uploadWait,
    );
  }

  /// Führt einen Schritt aus.  Liefert einen Grund, wenn der ganze Lauf enden muss.
  /// Fehler, die nur ein Element betreffen, überspringen dieses Element für diesen Lauf.
  Future<SyncStop?> _guarded(SyncAction action, _Run run) async {
    final String? itemId = action.itemId;
    SyncStop? skipOr(SyncStop stop, String reason) {
      if (itemId == null) {
        return stop;
      }
      // WHY ins Fehlerprotokoll: der Verlauf zeigt nur „nicht gesendet“ (UX E2).
      ErrorLog.record(reason, null, flow: 'sync ${action.runtimeType}');
      run.skipped.add(itemId);
      return null;
    }

    try {
      await _execute(action, run);
      return null;
    } on WebDavNetworkException catch (e) {
      // Kein Abbruch: was direkt geht, wird noch gesendet (PLAN §1 „lokal zuerst").
      Log.d(_tag, 'WebDAV nicht erreichbar bei $action: ${e.message}');
      run.serverDown = true;
      return null;
    } on WebDavAuthException {
      return SyncStop.auth;
    } on GroupMissingException {
      return SyncStop.notSetUp;
    } on WebDavStatusException catch (e) {
      return e.isServerFault ? SyncStop.server : skipOr(SyncStop.server, e.message);
    } on WebDavProtocolException catch (e) {
      return skipOr(SyncStop.server, e.message);
    } on _Skip catch (e) {
      return skipOr(SyncStop.server, e.reason);
    } on _Cancelled {
      Log.d(_tag, '$action vom Nutzer abgebrochen');
      return null;
    } on _SwitchedToDirect {
      Log.d(_tag, '$action angehalten: Direktweg erreicht jetzt alle');
      return null;
    } on FileSystemException catch (e) {
      return skipOr(SyncStop.server, 'Dateifehler: ${e.message}');
    }
  }

  Future<void> _execute(SyncAction action, _Run run) => switch (action) {
    FetchListing() => _fetchListing(run),
    RefreshDevices() => _refreshDevices(run),
    FetchItemDetail(:final String id) => _fetchDetail(id, run),
    PrepareOutbox(:final String id) => _prepare(id, run),
    UploadItem(:final String id) => _upload(id, run),
    SendDirect(:final String id, :final String deviceId, :final DirectRoute route) => _sendDirect(
      id,
      deviceId,
      route,
      run,
    ),
    RetryDirect(:final String id, :final String deviceId, :final Duration pause) => _retryDirect(
      id,
      deviceId,
      pause,
      run,
    ),
    VerifyAcks(:final String id, :final List<String> deviceIds) => _verifyAcks(id, deviceIds, run),
    FinishOutbox(:final String id, :final HistoryOutcome outcome, :final bool deleteRemote) =>
      _finishOutbox(id, outcome, run, deleteRemote: deleteRemote, failure: null),
    OfferIncoming(:final String id) => inbox.offer(_knownManifest(id)),
    DownloadItem(:final String id) => _download(id),
    WriteAck(:final String id, :final bool remotePresent) => _writeAck(
      id,
      run,
      remotePresent: remotePresent,
    ),
    ConfirmReceived(:final String id, :final DateTime receivedAt) => _confirmReceived(
      id,
      receivedAt,
      run,
    ),
    DropIncoming(:final String id, :final HistoryOutcome outcome) => inbox.drop(id, outcome),
    WriteDecline(:final String id) => _writeDecline(id, run),
    NotifyCancel(:final String id, :final String deviceId, :final DirectRoute route) =>
      _notifyCancel(id, deviceId, route, run),
    ForgetDeclined(:final String id) => inbox.forget(id),
    DeleteRemoteItem(:final String id) => _deleteRemoteItem(id, run),
    DeleteRemoteChunks(:final String id) => _deleteRemoteChunks(id),
  };

  void _forget(String id, _Run run) {
    run.items?.remove(id);
    run.fresh.remove(id);
    _details.remove(id);
    _envelopes.remove(id);
  }

  // --- Wissen holen ---

  Future<void> _fetchListing(_Run run) async {
    final DavListing? listing = await dav.list(ServerPaths.itemsDir);
    if (listing == null) {
      throw const GroupMissingException('Element-Ordner fehlt auf dem Server');
    }
    _noteServerTime(listing.serverTime);
    final Map<String, DateTime?> items = <String, DateTime?>{
      for (final DavEntry entry in listing.children)
        if (entry.isCollection && isValidId(entry.name)) entry.name: entry.modified,
    };
    run.items = items;
    _details.removeWhere((String id, _) => !items.containsKey(id));
    _envelopes.removeWhere((String id, _) => !items.containsKey(id));
  }

  Future<void> _refreshDevices(_Run run) async {
    final DeviceView view = await devices.refresh();
    lastDeviceView = view;
    run.devicesChecked = true;
    view.newlyPending.map(DevicePending.new).forEach(_emit);
  }

  Future<void> _fetchDetail(String id, _Run run) async {
    final DavListing? listing = await dav.list(ServerPaths.itemDir(id));
    if (listing == null) {
      _forget(id, run);
      return;
    }
    _noteServerTime(listing.serverTime);
    DavEntry? manifestEntry;
    DateTime? lastActivity = listing.self?.modified;
    final Map<String, DateTime?> acks = <String, DateTime?>{};
    final Map<int, int> chunks = <int, int>{};
    for (final DavEntry child in listing.children) {
      final DateTime? modified = child.modified;
      if (modified != null && (lastActivity == null || modified.isAfter(lastActivity))) {
        lastActivity = modified;
      }
      if (child.name == ServerPaths.manifestName) {
        manifestEntry = child;
      } else if (ServerPaths.chunkIndexOf(child.name) case final int index) {
        chunks[index] = child.size ?? -1;
      } else if (ServerPaths.ackDeviceOf(child.name) case final String deviceId) {
        acks[deviceId] = modified;
      }
    }
    final _Verified verified = manifestEntry == null
        ? _manifestMissing
        : await _verifyManifest(id, manifestEntry);
    _details[id] = RemoteItem(
      itemId: id,
      fetchedAt: _serverNow(),
      folderModified: run.items?[id],
      status: verified.status,
      manifest: verified.manifest,
      claimedSender: verified.claimedSender,
      manifestModified: manifestEntry?.modified,
      lastActivity: lastActivity,
      acks: acks,
      chunks: chunks,
    );
    run.fresh.add(id);
  }

  /// Manifest-Prüfung Schritte 1–2 (PROTOCOL §5): entschlüsseln, Absender vertraut, Signatur gültig.
  Future<_Verified> _verifyManifest(String id, DavEntry entry) async {
    final String fingerprint =
        entry.etag ?? '${entry.modified?.millisecondsSinceEpoch}-${entry.size}';
    _CachedEnvelope? cached = _envelopes[id];
    if (cached == null || cached.fingerprint != fingerprint) {
      final Uint8List? sealed = await dav.get(
        ServerPaths.manifestFile(id),
        maxBytes: config.maxMetaBytes,
      );
      if (sealed == null) {
        return _manifestMissing;
      }
      try {
        cached = _CachedEnvelope(
          fingerprint,
          await openSigned(key: identity.keys.meta, aad: Aad.manifest(id), sealed: sealed),
          null,
        );
      } on CodecException catch (e) {
        cached = _CachedEnvelope(fingerprint, null, e.failure);
      }
      _envelopes[id] = cached;
    }
    _Verified invalid(ManifestStatus status, {String? claimedSender}) {
      Log.d(_tag, 'Manifest $id verworfen: ${status.name}');
      return (status: status, manifest: null, claimedSender: claimedSender);
    }

    final SignedEnvelope? envelope = cached.envelope;
    if (envelope == null) {
      return invalid(
        cached.failure == CodecFailure.undecryptable
            ? ManifestStatus.undecryptable
            : ManifestStatus.malformed,
      );
    }
    final Manifest manifest;
    try {
      manifest = Manifest.fromJson(envelope.body);
    } on FormatException {
      return invalid(ManifestStatus.malformed);
    }
    if (manifest.itemId != id) {
      return invalid(ManifestStatus.malformed);
    }
    final Uint8List? senderKey = (await _trust()).devices[manifest.sender]?.publicKey;
    if (senderKey == null) {
      return invalid(ManifestStatus.unknownSender, claimedSender: manifest.sender);
    }
    if (!await envelope.isSignedBy(senderKey)) {
      return invalid(ManifestStatus.badSignature);
    }
    return (status: ManifestStatus.valid, manifest: manifest, claimedSender: null);
  }

  // --- Senden ---

  Future<OutboxEntry> _outboxEntry(String id) async =>
      await store.outboxEntry(id) ?? (throw _Skip('Outbox-Eintrag $id fehlt'));

  Future<void> _prepare(String id, _Run run) async {
    final OutboxEntry entry = await _outboxEntry(id);
    final OutboxMeta meta = entry.meta;
    final Set<String> others = (await _trust()).devices.keys.toSet()..remove(_self);
    final List<String> recipients = switch (meta.target) {
      SendToAll() => others.toList()..sort(),
      SendToDevices(:final List<String> deviceIds) => deviceIds,
      SendToFriend(:final String friendId) => <String>[friendId],
      null => throw _Skip('Outbox-Eintrag $id ohne Empfänger'),
    };
    // WHY: ein Manifest hat genau einen Schlüsselsatz – an einen Freund geht es allein, Gruppe
    // und Freund mischen sich nie (Plan F_freunde E5, E9).
    final bool sendable = switch (meta.target) {
      SendToFriend(:final String friendId) => await peers.friend(friendId) != null,
      _ => recipients.every(others.contains),
    };
    final File payload = store.outboxPayload(id);
    if (!await payload.exists()) {
      Log.d(_tag, 'Outbox $id: Daten fehlen');
      return _finishOutbox(
        id,
        HistoryOutcome.failed,
        run,
        deleteRemote: false,
        failure: FailureReason.sourceMissing,
      );
    }
    // WHY vor dem Manifest: dessen Prüfung nennt nur „ungültig", der Verlauf soll den Grund zeigen.
    if (await payload.length() > config.maxItemBytes) {
      Log.d(_tag, 'Outbox $id: größer als ${config.maxItemBytes} Bytes');
      return _finishOutbox(
        id,
        HistoryOutcome.failed,
        run,
        deleteRemote: false,
        failure: FailureReason.tooLarge,
      );
    }
    final DateTime prepareStart = clock();
    final Manifest manifest;
    try {
      if (!sendable) {
        throw const FormatException('Empfänger unbekannt');
      }
      manifest = Manifest(
        itemId: id,
        sender: _self,
        recipients: recipients,
        createdAt: meta.createdAt,
        kind: meta.kind,
        clipboard: meta.clipboard,
        ttlSec: sendTtl(
          clipboard: meta.clipboard,
          recipients: recipients.length,
          ttls: run.ttls,
        ).inSeconds,
        batchId: meta.batchId,
        name: meta.name,
        mime: meta.mime,
        size: await payload.length(),
        sha256: await sha256OfFile(payload),
        chunkSize: chunkBytes,
        chunkCount: Manifest.chunkCountFor(await payload.length(), chunkBytes),
        dek: randomBytes(aeadKeyBytes),
      );
    } on FormatException catch (e) {
      // Kein Empfänger, zu groß, Name zu lang … → lässt sich nie senden.
      Log.d(_tag, 'Outbox $id nicht sendbar: ${e.message}');
      return _finishOutbox(
        id,
        HistoryOutcome.failed,
        run,
        deleteRemote: false,
        failure: FailureReason.notSendable,
      );
    }
    await store.saveOutboxState(
      id,
      OutboxState(
        manifest: manifest,
        committed: false,
        delivered: const <String, DateTime>{},
        declined: const <String>{},
        transfers: const <String, TransferRecord>{},
        prepareTime: clock().difference(prepareStart),
        wayFailures: const <WayFailure>[],
      ),
    );
  }

  /// Quelldatei öffnen.  Fehlt sie oder passt sie nicht mehr zum Manifest, ist das Element
  /// nie mehr sendbar → abschließen und `null`.
  Future<ChunkSource?> _openSource(String id, Manifest manifest, _Run run) async {
    final ChunkSource? source = await ChunkSource.open(store.outboxPayload(id), manifest);
    if (source == null) {
      Log.d(_tag, 'Outbox $id: Daten fehlen oder wurden verändert');
      await _finishOutbox(
        id,
        HistoryOutcome.failed,
        run,
        deleteRemote: false,
        failure: FailureReason.sourceMissing,
      );
    }
    return source;
  }

  /// Empfänger [deviceId] eines eigenen Elements, passend zu dessen Sendeziel (E5): an einen
  /// Freund nur dieser Freund, sonst nur ein eigenes Gerät.  WHY nach Ziel statt nach ID: ein
  /// Gerät, das die Gruppe verließ und später Freund wurde, bekäme sonst ein Gruppen-Element.
  Future<Peer?> _peerOf(String id, String deviceId) async =>
      switch ((await _outboxEntry(id)).meta.target) {
        SendToFriend(:final String friendId) =>
          friendId == deviceId ? await peers.friend(deviceId) : null,
        _ => (await peers.group()).where((Peer p) => p.id == deviceId).firstOrNull,
      };

  /// Manifest mit [keys]: Gruppe (WebDAV, eigene Geräte) bzw. die des Freundes (Direktweg).
  Future<Uint8List> _sealManifest(Manifest manifest, GroupKeys keys) => sealSigned(
    key: keys.meta,
    aad: Aad.manifest(manifest.itemId),
    body: manifest.toJson(),
    signer: identity.keyPair,
  );

  /// PROTOCOL §6: hello → Manifest → fehlende Chunks → commit (Antwort = Bestätigung).
  Future<void> _sendDirect(String id, String deviceId, DirectRoute route, _Run run) async {
    final DirectPath path = direct ?? (throw const _Skip('Direktweg ist nicht eingerichtet'));
    final OutboxState state = (await _outboxEntry(id)).state!;
    final Manifest manifest = state.manifest;
    final Peer peer =
        await _peerOf(id, deviceId) ?? (throw _Skip('Empfänger $deviceId nicht vertraut'));
    final ChunkSource? source = await _openSource(id, manifest, run);
    if (source == null) {
      return;
    }
    final TransferTicket ticket = transfers.begin(
      itemId: id,
      direction: TransferDirection.send,
      way: wayOfAddress(route.kind),
      total: sealedTotal(manifest),
      stages: state.stagesBefore,
    );
    // WHY nur, wenn es schneller ginge: auf dem besten Weg wäre jede Prüfung vergeblich.
    final _UpgradeWatch? watch = canBeFaster(route.kind)
        ? _UpgradeWatch(
            upgradeEvery,
            () => _fasterWay(id, run, deviceId: deviceId, current: route.kind),
            _watches,
          )
        : null;
    final DirectResult result;
    try {
      result = await path.client.send(
        route: route,
        peer: peer,
        manifest: manifest,
        sealedManifest: await _sealManifest(manifest, peer.keys),
        sealedChunk: (int i) => source.sealed(i, ticket.time),
        onBytes: ticket.add,
        stop: () => _interrupted.contains(id),
        switchRoute: () => watch?.switching ?? false,
        sealedCancel: () => _sealCancel(id, peer.keys),
      );
    } on Object {
      ticket.abort();
      rethrow;
    } finally {
      watch?.stop();
      await source.close();
    }
    // WHY hier enden: die Prüfung der Bestätigung gehört nicht mehr zur Übertragung.
    final TransferRecord record = ticket.end();
    switch (result) {
      case DirectDelivered(:final Uint8List ack) || DirectDeclined(:final Uint8List ack):
        final Ack? checked = await _checkAck(ack, id, deviceId, peer.device.publicKey, peer.keys);
        // WHY Art der Antwort und Inhalt müssen passen: sonst ist sie nicht zu deuten.
        if (checked == null || checked.declined != (result is DirectDeclined)) {
          Log.d(_tag, 'Direkt $id an $deviceId: Bestätigung oder Absage ungültig');
          run.directRefused.add((itemId: id, deviceId: deviceId));
          return;
        }
        // Erst die Bestätigung sichern, dann „zugestellt" – nie umgekehrt.
        // WHY auch die Absage: geht das Element doch noch auf WebDAV, liegt sie dort mit.
        await store.saveOutboxAck(id, deviceId, ack);
        await store.saveOutboxState(id, _withAck(state, checked, record));
      case DirectSwitched():
        Log.d(_tag, 'Direkt $id an $deviceId: schnellerer Weg da → wechseln');
        run.upgraded.add((itemId: id, deviceId: deviceId));
      case DirectStopped():
        Log.d(_tag, 'Direkt $id an $deviceId: vom Nutzer abgebrochen');
        run.cancelNotified.add((itemId: id, deviceId: deviceId));
      case DirectRefused():
        Log.d(_tag, 'Direkt $id an $deviceId abgelehnt → nächster Weg');
        run.directRefused.add((itemId: id, deviceId: deviceId));
        await _noteWayFailure(
          id,
          WayFailure(
            deviceId: deviceId,
            way: wayOfAddress(route.kind),
            fault: const DirectFault(step: DirectStep.manifest, problem: DirectProblem.refused),
          ),
        );
      case DirectFailed(:final DirectFault fault):
        Log.d(_tag, 'Direkt $id an $deviceId über $route gescheitert: $fault → nächster Weg');
        run.directFailed.add((itemId: id, deviceId: deviceId, kind: route.kind));
        if (run.upgraded.contains((itemId: id, deviceId: deviceId))) {
          run.upgradeFailed.add((itemId: id, deviceId: deviceId));
        }
        (run.failedRoutes[(itemId: id, deviceId: deviceId)] ??= <DirectRoute>{}).add(route);
        path.facts.reportFailure(deviceId, route);
        await _noteWayFailure(
          id,
          WayFailure(deviceId: deviceId, way: wayOfAddress(route.kind), fault: fault),
        );
    }
  }

  /// Gibt es jetzt einen schnelleren Weg?  [deviceId]/[current] gesetzt = laufende
  /// Direkt-Übertragung; sonst laufender WebDAV-Upload.  Prüft vorher bekannte, gerade nicht
  /// frische Wege per `hello` (z. B. WLAN, nachdem die Gegenseite wieder im Vordergrund ist);
  /// entschieden wird in `decide` ([fasterDirectRoute], [directReachesAll]).
  Future<bool> _fasterWay(String id, _Run run, {String? deviceId, AddressKind? current}) async {
    final DirectPath? path = direct;
    final OutboxEntry entry = await _outboxEntry(id);
    final OutboxState? state = entry.state;
    if (path == null || state == null) {
      return false;
    }
    final List<String> targets = switch (deviceId) {
      final String d => <String>[d],
      null => state.manifest.recipients.where((String d) => !state.isDone(d)).toList(),
    };
    final Map<String, List<DirectRoute>> fresh = path.facts.routes();
    for (final String target in targets) {
      final Peer? peer = await _peerOf(id, target);
      final List<DirectRoute> candidates = upgradeCandidates(
        known: path.facts.known(target),
        fresh: fresh[target] ?? const <DirectRoute>[],
        current: current,
      );
      for (final DirectRoute route in candidates) {
        if (peer != null && await path.client.hello(route, peer) != null) {
          path.facts.reportSuccess(target, route);
          run.directFailed.remove((itemId: id, deviceId: target, kind: route.kind));
        }
      }
    }
    final SyncSnapshot snapshot = await _snapshot(
      run,
      foreground: run.foreground,
      askAbove: run.askAbove,
      webdavMax: run.webdavMax,
    );
    return switch ((deviceId, current)) {
      (final String d, final AddressKind kind) => fasterDirectRoute(
        entry,
        snapshot,
        deviceId: d,
        current: kind,
      ),
      _ => directReachesAll(entry, snapshot),
    };
  }

  /// Wiederholungsrunde: nach [wait] die gescheiterten Wege neu prüfen (`hello`); was antwortet,
  /// gilt wieder als erreichbar.  Danach darf `decide` erneut WLAN → Tailnet versuchen.
  Future<void> _retryDirect(String id, String deviceId, Duration wait, _Run run) async {
    final DirectPath path = direct ?? (throw const _Skip('Direktweg ist nicht eingerichtet'));
    final DirectTarget target = (itemId: id, deviceId: deviceId);
    run.directRetries[target] = (run.directRetries[target] ?? 0) + 1;
    await pause(wait);
    final Peer? peer = await _peerOf(id, deviceId);
    for (final DirectRoute route in run.failedRoutes[target] ?? const <DirectRoute>{}) {
      final bool ok = peer != null && await path.client.hello(route, peer) != null;
      Log.d(
        _tag,
        'Wiederholung $id an $deviceId über $route: ${ok ? 'erreichbar' : 'nicht erreichbar'}',
      );
      if (ok) {
        // WHY nur dieser Weg: was nicht antwortet, bleibt gescheitert → nächste Runde bzw. WebDAV.
        path.facts.reportSuccess(deviceId, route);
        run.directFailed.remove((itemId: id, deviceId: deviceId, kind: route.kind));
      }
    }
  }

  /// Geprüfte Bestätigung oder Absage von [ack].deviceId eintragen.
  /// [record] = Übertragung zu ihm (`null` = keine gemessen).
  OutboxState _withAck(OutboxState state, Ack ack, TransferRecord? record) => ack.declined
      ? state.copyWith(declined: <String>{...state.declined, ack.deviceId})
      : state.copyWith(
          delivered: <String, DateTime>{...state.delivered, ack.deviceId: ack.receivedAt},
          transfers: <String, TransferRecord>{
            ...state.transfers,
            if (record case final TransferRecord r) ack.deviceId: r,
          },
        );

  /// Einem Empfänger direkt melden, dass dieses Element abgebrochen ist.  Ein Versuch je Lauf.
  Future<void> _notifyCancel(String id, String deviceId, DirectRoute route, _Run run) async {
    run.cancelNotified.add((itemId: id, deviceId: deviceId));
    final DirectPath path = direct ?? (throw const _Skip('Direktweg ist nicht eingerichtet'));
    final Peer? peer = await _peerOf(id, deviceId);
    if (peer == null) {
      return;
    }
    final bool told = await path.client.cancel(
      route: route,
      peer: peer,
      itemId: id,
      sealedCancel: await _sealCancel(id, peer.keys),
    );
    Log.d(_tag, 'Abbruch $id an $deviceId gemeldet: $told');
  }

  /// Signierte Abbruch-Nachricht für den Direktweg (PROTOCOL §6 „Abbrechen").
  Future<Uint8List> _sealCancel(String id, GroupKeys keys) => sealSigned(
    key: keys.meta,
    aad: Aad.cancel(id),
    body: SenderCancel(itemId: id, sender: _self).toJson(),
    signer: identity.keyPair,
  );

  /// Merkt, welcher Weg warum nicht geklappt hat (Verlauf).  Liest den Stand neu.
  Future<void> _noteWayFailure(String id, WayFailure failure) async {
    final OutboxState state = (await _outboxEntry(id)).state!;
    await store.saveOutboxState(
      id,
      state.copyWith(wayFailures: addWayFailure(state.wayFailures, failure)),
    );
  }

  /// PROTOCOL §5 „Senden": Ordner → fehlende Chunks → manifest.tmp → MOVE.
  Future<void> _upload(String id, _Run run) async {
    final OutboxState state = (await _outboxEntry(id)).state!;
    final Manifest manifest = state.manifest;
    final ChunkSource? source = await _openSource(id, manifest, run);
    if (source == null) {
      return;
    }
    TransferRecord? uploadRecord;
    try {
      final String dir = ServerPaths.itemDir(id);
      await dav.mkcol(dir);
      // Ab jetzt liegt das Element auf dem Server, auch wenn die Liste dieses Laufs älter ist.
      run.items?.putIfAbsent(id, () => null);
      final DavListing? listing = await dav.list(dir);
      if (listing == null) {
        throw const _Skip('Ordner nach dem Anlegen nicht lesbar');
      }
      final Map<String, int?> present = <String, int?>{
        for (final DavEntry e in listing.children) e.name: e.size,
      };
      if (!present.containsKey(ServerPaths.manifestName)) {
        // Fortsetzen: Chunk mit genau der erwarteten Größe gilt als vorhanden.
        bool uploaded(int i) => present[ServerPaths.chunkName(i)] == sealedChunkLength(manifest, i);
        final List<int> indices = List<int>.generate(manifest.chunkCount, (int i) => i);
        final TransferTicket ticket = transfers.begin(
          itemId: id,
          direction: TransferDirection.send,
          way: TransferWay.webdav,
          total: sealedTotal(manifest),
          stages: state.stagesBefore,
          alreadyDone: indices
              .where(uploaded)
              .map((int i) => sealedChunkLength(manifest, i))
              .fold(0, (int a, int b) => a + b),
        );
        // WHY nur mit Direktweg: sonst kann es nie schneller gehen.
        final _UpgradeWatch? watch = direct == null
            ? null
            : _UpgradeWatch(upgradeEvery, () => _fasterWay(id, run), _watches);
        try {
          for (final int i in indices.where((int i) => !uploaded(i))) {
            _checkInterrupt(id);
            if (watch?.switching ?? false) {
              run.upgraded.addAll(
                manifest.recipients
                    .where((String d) => !state.isDone(d))
                    .map((String d) => (itemId: id, deviceId: d)),
              );
              throw const _SwitchedToDirect();
            }
            await dav.put(
              ServerPaths.chunkFile(id, i),
              await source.sealed(i, ticket.time),
              timeout: config.chunkRequestTimeout,
              onBytes: ticket.add,
            );
          }
        } on Object {
          ticket.abort();
          rethrow;
        } finally {
          watch?.stop();
        }
        // WHY gilt für alle noch offenen Empfänger: sie holen genau diesen Upload ab.
        uploadRecord = ticket.end();
        // Direkt erhaltene Bestätigungen mitgeben, damit die Aufräum-Regeln greifen (PROTOCOL §6).
        // WHY vor dem Manifest: wer das Manifest sieht, sieht auch schon, wer bestätigt hat.
        for (final String deviceId in <String>{...state.delivered.keys, ...state.declined}) {
          final Uint8List? ack = await store.outboxAck(id, deviceId);
          if (ack != null) {
            await dav.put(ServerPaths.ackFile(id, deviceId), ack);
          }
        }
        // WHY hier nochmals: lagen alle Chunks schon da, prüfte die Schleife oben nie.
        _checkInterrupt(id);
        // WHY fest die Gruppe: auf WebDAV liegt nie ein Element an einen Freund (`decide`).
        await dav.put(
          ServerPaths.manifestTmpFile(id),
          await _sealManifest(manifest, identity.keys),
        );
        // WHY MOVE: Empfänger sehen nie ein halbes Manifest (Existenz = Commit).
        await dav.move(ServerPaths.manifestTmpFile(id), ServerPaths.manifestFile(id));
      }
    } finally {
      await source.close();
    }
    await store.saveOutboxState(
      id,
      state.copyWith(
        committed: true,
        transfers: <String, TransferRecord>{
          ...state.transfers,
          if (uploadRecord case final TransferRecord upload)
            for (final String deviceId in manifest.recipients.where((String d) => !state.isDone(d)))
              deviceId: upload,
        },
      ),
    );
    await store.deleteOutboxPayload(id);
  }

  Future<void> _verifyAcks(String id, List<String> deviceIds, _Run run) async {
    OutboxState state = (await _outboxEntry(id)).state!;
    final TrustState trust = await _trust();
    for (final String deviceId in deviceIds) {
      final Uint8List? sealed = await dav.get(
        ServerPaths.ackFile(id, deviceId),
        maxBytes: config.maxMetaBytes,
      );
      final Ack? ack = sealed == null
          ? null
          : await _checkAck(
              sealed,
              id,
              deviceId,
              trust.devices[deviceId]?.publicKey,
              identity.keys,
            );
      if (ack == null) {
        Log.d(_tag, 'Bestätigung $id von $deviceId ungültig');
        run.rejectedAcks.add('$id/$deviceId');
      } else {
        state = _withAck(state, ack, null);
      }
    }
    await store.saveOutboxState(id, state);
  }

  /// Prüft eine Bestätigung – gleich, auf welchem Weg sie kam.
  /// `null`, wenn sie nicht lesbar ist, nicht zu Element und Gerät passt oder nicht von
  /// [signerKey] stammt.
  Future<Ack?> _checkAck(
    Uint8List sealed,
    String itemId,
    String deviceId,
    Uint8List? signerKey,
    GroupKeys keys,
  ) async {
    if (signerKey == null) {
      return null;
    }
    try {
      final SignedEnvelope envelope = await openSigned(
        key: keys.meta,
        aad: Aad.ack(itemId, deviceId),
        sealed: sealed,
      );
      final Ack ack = Ack.fromJson(envelope.body);
      final bool matches = ack.itemId == itemId && ack.deviceId == deviceId;
      return matches && await envelope.isSignedBy(signerKey) ? ack : null;
    } on CodecException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _finishOutbox(
    String id,
    HistoryOutcome outcome,
    _Run run, {
    required bool deleteRemote,
    required FailureReason? failure,
  }) async {
    if (deleteRemote) {
      await _deleteRemoteItem(id, run);
    }
    final OutboxEntry? entry = await store.outboxEntry(id);
    final OutboxState? state = entry?.state;
    if (state != null) {
      await store.addHistory(
        HistoryEntry.of(
          state.manifest,
          direction: HistoryDirection.sent,
          outcome: outcome,
          at: clock(),
          transfers: state.transfers,
          failure: failure,
          wayFailures: state.wayFailures,
          friendId: null,
        ),
      );
    } else if (entry != null) {
      // Nie vorbereitet → es gibt nur die Angaben der Quelle.
      await store.addHistory(
        HistoryEntry(
          itemId: id,
          direction: HistoryDirection.sent,
          outcome: outcome,
          kind: entry.meta.kind,
          clipboard: entry.meta.clipboard,
          name: entry.meta.clipboard ? null : entry.meta.name,
          size: 0,
          peers: const <String>[],
          at: clock(),
          transfers: const <String, TransferRecord>{},
          failure: failure,
          wayFailures: const <WayFailure>[],
          friendId: null,
        ),
      );
    }
    await _outboxLocked(() => store.removeOutbox(id));
    _interrupted.remove(id);
    _emit(OutboxFinished(id, outcome));
  }

  // --- Empfangen (Zustand und Prüfungen: `inbox.dart`) ---

  Manifest _knownManifest(String id) =>
      _details[id]?.manifest ?? (throw _Skip('Manifest $id nicht mehr bekannt'));

  /// PROTOCOL §5: fehlende Chunks laden → Inbox prüft und schreibt → SHA-256 über alles.
  Future<void> _download(String id) async {
    final InboxEntry entry =
        await inbox.open(
          (await store.inboxEntry(id))?.manifest ?? _knownManifest(id),
          direct: false,
        ) ??
        (throw _Skip('Eingang $id passt nicht zum Manifest'));
    if (entry.status != InboxStatus.downloading) {
      return; // Inzwischen auf anderem Weg fertig geworden.
    }
    final Manifest manifest = entry.manifest;
    final TransferTicket ticket = transfers.begin(
      itemId: id,
      direction: TransferDirection.receive,
      way: TransferWay.webdav,
      total: sealedTotal(manifest),
      alreadyDone: entry.doneChunks
          .map((int i) => sealedChunkLength(manifest, i))
          .fold(0, (int a, int b) => a + b),
    );
    try {
      for (int i = 0; i < manifest.chunkCount; i++) {
        if (entry.doneChunks.contains(i)) {
          continue;
        }
        final Uint8List? sealed;
        try {
          sealed = await dav.get(
            ServerPaths.chunkFile(id, i),
            maxBytes: sealedChunkLength(manifest, i),
            timeout: config.chunkRequestTimeout,
            onBytes: ticket.add,
          );
        } on WebDavProtocolException {
          return await inbox.reject(id, 'Chunk $i größer als erlaubt');
        }
        if (sealed == null) {
          throw _Skip('Chunk $i von $id fehlt auf dem Server');
        }
        switch (await inbox.addChunk(id, i, sealed, direct: false, time: ticket.time)) {
          case ChunkResult.stored:
            break;
          case ChunkResult.bad:
            return await inbox.reject(id, 'Chunk $i passt nicht zum Manifest');
          case ChunkResult.notOpen:
            return; // Inzwischen abgeschlossen oder verworfen.
        }
      }
      await inbox.finish(id, ticket: ticket);
    } finally {
      // Nach `end` ohne Wirkung; sonst (Abbruch, Fehler) verschwindet die Anzeige.
      ticket.abort();
    }
  }

  /// Bestätigung auf den Server legen.  Ist der Ordner inzwischen gelöscht, braucht sie niemand mehr.
  Future<void> _putAck(String id, Uint8List sealed, _Run run) async {
    try {
      await dav.put(ServerPaths.ackFile(id, _self), sealed);
    } on WebDavStatusException catch (e) {
      if (e.status != 404 && e.status != 409) {
        rethrow;
      }
    }
    // Stand neu holen: evtl. sind jetzt alle Bestätigungen da (→ Daten löschen).
    _details.remove(id);
    run.fresh.remove(id);
  }

  Future<void> _writeAck(String id, _Run run, {required bool remotePresent}) async {
    final InboxEntry entry = await store.inboxEntry(id) ?? (throw _Skip('Eingang $id fehlt'));
    if (entry.status != InboxStatus.received) {
      return; // Inzwischen bestätigt (Direktweg).
    }
    if (remotePresent) {
      await _putAck(id, await inbox.sealAck(id, entry.receivedAt ?? clock(), identity.keys), run);
    }
    await inbox.markAcked(id);
  }

  Future<void> _writeDecline(String id, _Run run) async =>
      _putAck(id, await inbox.sealDecline(id, identity.keys), run);

  Future<void> _confirmReceived(String id, DateTime receivedAt, _Run run) async =>
      _putAck(id, await inbox.sealAck(id, receivedAt, identity.keys), run);

  // --- Aufräumen ---

  Future<void> _deleteRemoteItem(String id, _Run run) async {
    await dav.deleteDir(ServerPaths.itemDir(id));
    _forget(id, run);
  }

  Future<void> _deleteRemoteChunks(String id) async {
    final RemoteItem? detail = _details[id];
    if (detail == null) {
      return;
    }
    for (final int index in detail.chunks.keys) {
      await dav.deleteFile(ServerPaths.chunkFile(id, index));
    }
    _details[id] = detail.withoutChunks();
  }
}
