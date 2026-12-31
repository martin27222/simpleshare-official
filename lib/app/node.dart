// WHAT: Das laufende Gerät: baut Kern (Sync, Direktweg, Finden) und Plattform zusammen und hält den Ist-Zustand am Soll aus `runPlan` (PLAN §4).
// WHY: ein Objekt: App-Fenster, Hintergrunddienst und Hintergrund-Abruf benutzen dasselbe – es gibt genau einen Sync je Gerät.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:simpleshare/app/activity.dart';
import 'package:simpleshare/app/deliverer.dart';
import 'package:simpleshare/app/friends.dart';
import 'package:simpleshare/app/links.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/plan.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/way_details.dart';
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/ports.dart';
import 'package:simpleshare/core/direct/server.dart';
import 'package:simpleshare/core/discovery/discovery.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/friends/device_share.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/friend_sync.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/sync/progress.dart';
import 'package:simpleshare/core/sync/scheduler.dart';
import 'package:simpleshare/core/webdav/client.dart';

const String _tag = 'node';

class AppNode {
  AppNode._({
    required this.identity,
    required this.store,
    required this.settingsStore,
    required this.port,
    required this.policy,
    required this.clock,
    required this.directPort,
    required this.dav,
    required this.reachability,
    required this._settings,
    required this.friendBook,
  }) : peers = Peers(identity: identity, store: store, friends: friendBook);

  /// Startet den Knoten im Zustand „App geschlossen".  Die Plattform meldet danach [setAppOpen].
  /// [directPort] und [chunkBytes] übergeben nur Tests.
  static Future<AppNode> start({
    required Identity identity,
    required LocalStore store,
    required SettingsStore settingsStore,
    required PlatformPort port,
    required SecretStore secrets,
    PeerPolicy policy = const PeerPolicy(allowLoopback: false),
    Clock clock = systemClock,
    int directPort = config.directDefaultPort,
    int chunkBytes = config.chunkBytes,
    Future<Uint8List> Function() linkPage = loadLinkPage,
    http.Client Function()? linkHttp,
  }) async {
    final AppNode node = AppNode._(
      identity: identity,
      store: store,
      settingsStore: settingsStore,
      port: port,
      policy: policy,
      clock: clock,
      directPort: directPort,
      dav: await openGroupServer(identity.account, dataDir: store.root, clock: clock),
      reachability: Reachability(clock: clock),
      settings: await settingsStore.load(),
      friendBook: FriendBook(secrets),
    );
    node.client = DirectClient(
      identity: identity,
      policy: policy,
      ownPort: () => node.receivePort,
      stall: config.directStall,
    );
    node.engine = SyncEngine(
      identity: identity,
      store: store,
      dav: node.dav,
      peers: node.peers,
      direct: (client: node.client, facts: node.reachability),
      clock: clock,
      chunkBytes: chunkBytes,
    );
    node.discovery = Discovery(
      identity: identity,
      store: store,
      dav: node.dav,
      client: node.client,
      reachability: node.reachability,
      peers: node.peers,
      policy: policy,
      ownPort: () => node.receivePort,
      clock: clock,
      localAddresses: () async => node._plan.ownAddresses,
    );
    node._deliverer = Deliverer(
      store: store,
      port: port,
      consume: node.engine.consume,
      settings: () async => node._settings,
      notify: node._notify,
      cancel: node._cancelNotice,
      platform: identity.platform,
      friends: node.friendBook,
      clock: clock,
    );
    node.friendSync = FriendSync(
      identity: identity,
      store: store,
      dav: node.dav,
      book: node.friendBook,
      clock: clock,
    );
    node.deviceShare = DeviceShare(
      identity: identity,
      store: store,
      peers: node.peers,
      client: node.client,
      reachability: node.reachability,
      clock: clock,
    );
    node.links = LinkService(node: node, secrets: secrets, page: linkPage, publicHttp: linkHttp);
    node.friends = FriendsService(node: node, book: node.friendBook);
    node._subscriptions
      ..add(node.friends.window.changes.listen((_) => node._changed()))
      ..add(node.engine.events.listen(node._onEvent))
      ..add(port.networkChanges.listen((_) => unawaited(node.networkChanged())))
      ..add(node.reachability.changes.listen((_) => node._changed()))
      ..add(node.reachability.reached.listen(node._onReached));
    await node.reconcile();
    return node;
  }

  final Identity identity;
  final LocalStore store;
  final SettingsStore settingsStore;
  final PlatformPort port;
  final PeerPolicy policy;
  final Clock clock;
  final int directPort;
  final ServerFiles dav;
  final Reachability reachability;

  /// Freundesliste (PLAN D45); Schlüssel und Freunde für den Kern über [peers].
  final FriendBook friendBook;
  final Peers peers;
  late final DirectClient client;
  late final SyncEngine engine;
  late final Discovery discovery;
  late final Deliverer _deliverer;

  /// „Link für andere" (PLAN_PUBLIC_LINKS).
  late final LinkService links;

  /// Freunde ohne gemeinsame Gruppe (PLAN D45).
  late final FriendsService friends;
  late final FriendSync friendSync;
  late final DeviceShare deviceShare;

  final List<StreamSubscription<void>> _subscriptions = <StreamSubscription<void>>[];
  final StreamController<Notice> _notices = StreamController<Notice>.broadcast();
  final StreamController<void> _changes = StreamController<void>.broadcast();

  AppSettings _settings;
  bool _appOpen = false;

  /// Wann die App zuletzt geschlossen wurde; `null` = offen oder seit dem Start nie offen.
  DateTime? _closedAt;
  Timer? _graceTimer;
  Timer? _expiryTimer;

  /// Gesetzt vom ersten Abgleich in [start]; vorher läuft nichts, was ihn liest.
  late RunPlan _plan;

  /// Netz-Fakten des letzten Abgleichs (Anzeige „Vertraute WLANs", PLAN D27).
  NetworkFacts _network = NetworkFacts.none;
  DirectServer? _server;

  /// Port für das nächste Öffnen: der zuletzt benutzte, anfangs [directPort].
  /// WHY merken: ist [directPort] belegt (zweites Profil auf demselben Handy), gäbe jedes Öffnen
  /// der App einen neuen Zufalls-Port – die anderen Geräte prüften dann den alten.
  late int _port = directPort;
  List<String> _bound = const <String>[];
  Timer? _pollTimer;
  Duration? _pollEvery;
  BackgroundPlan? _background;
  String? _shareTargets;
  Future<void> _searching = Future<void>.value();
  ({SyncReport report, DateTime at})? _lastSync;
  Future<SyncReport>? _running;
  Future<SyncReport>? _queued;
  bool _disposed = false;
  Future<void> _tail = Future<void>.value();

  AppSettings get settings => _settings;

  /// Netz, wie es der letzte Abgleich gesehen hat.  WHY derselbe Stand wie der Port: die Anzeige
  /// „vertraut" passt so immer zu dem, was gerade offen ist.
  NetworkFacts get network => _network;

  /// Ergebnis und Zeitpunkt des letzten Laufs (Statusanzeige WebDAV, PLAN D24).  `null` = noch keiner.
  ({SyncReport report, DateTime at})? get lastSync => _lastSync;

  bool get appOpen => _appOpen;

  /// Eigene Adressen, über die der Direktweg läuft (Detailansicht).
  List<InternetAddress> get ownAddresses => _plan.ownAddresses;

  /// Größengrenze, die gerade gilt (PLAN D9); `null` = keine.
  int? get askAbove => _plan.askAbove;

  /// Eigene Elemente, die auf „trotzdem senden" warten → Weg (PLAN D9).
  Map<String, HeldWay> get held => engine.lastHeld;

  /// Port des laufenden Direktempfangs; `null` = Port ist zu.
  /// WHY `_bound`: ohne Adresse lebt der Server nur noch für laufende Übertragungen weiter.
  int? get receivePort => _bound.isEmpty ? null : _server?.port;

  /// Eigene Adressen, an denen der Empfangs-Port gerade lauscht.
  List<String> get listening => _bound;

  /// Hinweise, solange die App offen ist (sonst gehen sie als Benachrichtigung ans System).
  Stream<Notice> get notices => _notices.stream;

  /// Irgendetwas Sichtbares hat sich geändert (Verlauf, Eingang, Geräte, Erreichbarkeit).
  Stream<void> get changes => _changes.stream;

  // --- Eingänge von Plattform und Oberfläche ---

  /// App bzw. Fenster ist sichtbar geworden oder verschwunden.
  Future<void> setAppOpen(bool open) async {
    _closedAt = switch ((open, _appOpen)) {
      (true, _) => null,
      (false, true) => clock(),
      (false, false) => _closedAt,
    };
    _appOpen = open;
    await reconcile();
    if (open) {
      // PLAN D10/D22: beim Öffnen immer abrufen und suchen; niemand wartet auf die Suche.
      unawaited(searchDevices());
      await sync();
    }
  }

  Future<void> updateSettings(AppSettings settings) async {
    await settingsStore.save(settings);
    _settings = settings;
    await reconcile();
    _changed();
  }

  /// Netz oder Adresse hat sich geändert → Port neu binden, den anderen Bescheid sagen (PLAN D22).
  Future<void> networkChanged() async {
    await reconcile();
    // WHY sofort: die Anzeige „vertraut"/„nicht lesbar" soll nicht auf die Suche warten.
    _changed();
    await searchDevices();
  }

  /// Sucht die anderen Geräte auf allen Wegen (PLAN D22).  Zwischenergebnisse gelten sofort.
  Future<void> searchDevices() => _searching = discovery.refresh().then<void>(
    (_) => _changed(),
    onError: (Object e) => Log.d(_tag, 'Suche gescheitert: $e'),
  );

  /// Alle Wege zu allen Geräten neu prüfen (Knopf oben rechts): Suche ohne Mindestabstand + Abruf.
  Future<void> checkAll() async {
    final Future<void> search = discovery.refreshNow().then<void>((_) => _changed());
    // WHY merken: [dispose] wartet, bis keine Suche mehr schreibt.
    _searching = search.then<void>((_) {}, onError: (Object _) {});
    await Future.wait(<Future<void>>[search, sync()]);
  }

  /// Einen Weg zu einem Gerät neu prüfen (Knopf je Zeile).  WebDAV = ein Abruf.
  Future<void> checkWay(String deviceId, Way way) async {
    switch (way.kind) {
      case null:
        await sync();
      case final AddressKind kind:
        await discovery.checkWay(deviceId, kind);
        _changed();
    }
  }

  /// Bereich `a.b.c.*` nach [deviceId] durchsuchen.  Ergebnis: gefundene Adresse oder `null`.
  Future<String?> searchRange(String deviceId, AddressRange range) async {
    final String? ip = await discovery.searchRange(deviceId, range);
    _changed();
    return ip;
  }

  /// Nutzer hat „Kopieren" getippt (PLAN D12).
  Future<void> copyNow(String itemId) async {
    await _deliverer.copyNow(itemId);
    _changed();
  }

  /// Elemente eines Freundes, die auf „Annehmen“ warten (Plan F_freunde E10).
  Future<Set<String>> awaitingAcceptance() => _deliverer.awaitingAcceptance();

  /// Wartende Eingänge erneut zustellen (z. B. nach „Immer annehmen“).
  Future<void> deliverWaiting() async {
    await _deliverer.resume();
    _changed();
  }

  Future<void> acceptItem(String itemId) async {
    await _deliverer.accept(itemId);
    _changed();
  }

  Future<void> declineItem(String itemId) async {
    await _deliverer.decline(itemId);
    _changed();
  }

  /// Elemente, die auf die Wahl des Speicherorts warten.
  Future<List<InboxEntry>> waitingForPlace() => _deliverer.waitingForPlace();

  /// Nutzer hat den Speicherort für [itemId] (und dessen Stapel) gewählt.
  Future<void> saveChosen(String itemId, SaveTarget target) async {
    await _deliverer.saveChosen(itemId, target);
    _changed();
  }

  /// Nutzer hat bei einem wartenden großen Element „Senden" getippt (PLAN D9).
  Future<void> sendLarge(String itemId) async {
    await engine.approveLarge(itemId);
    _cancelNotice(_heldKey(itemId));
    await sync();
  }

  static String _heldKey(String itemId) => 'held-$itemId';

  /// Nutzer hat „X" getippt (ein Element oder ein ganzer Stapel).  Ausgang: nicht mehr senden,
  /// Server-Kopie löschen.  Eingang: Daten löschen, dem Sender absagen (PROTOCOL §5 „Abbrechen").
  Future<void> cancel(Iterable<ActivityItem> items) async {
    for (final ActivityItem item in items.where((ActivityItem i) => i.cancellable)) {
      switch (item.direction) {
        case TransferDirection.send:
          await engine.cancelOutbox(item.itemId);
          _cancelNotice(_heldKey(item.itemId));
        case TransferDirection.receive:
          await engine.declineIncoming(item.itemId);
      }
    }
    _changed();
    await sync();
  }

  /// Nutzer hat „Herunterladen" getippt (PLAN D11).
  Future<void> download(String itemId) async {
    await engine.requestDownload(itemId);
    await sync();
  }

  /// Ein Lauf: abrufen, senden, empfangen, zustellen.
  /// Läuft schon einer, folgt danach genau EIN weiterer für alle, die inzwischen gerufen haben.
  /// WHY: ein Aufrufer (z. B. „Herunterladen") braucht einen Lauf, der NACH seinem Wunsch beginnt;
  /// der Abruf-Takt soll aber keine Schlange bilden, wenn ein Lauf Minuten dauert.
  Future<SyncReport> sync() {
    if (_disposed) {
      throw StateError('Knoten ist beendet');
    }
    final Future<SyncReport>? running = _running;
    if (running == null) {
      return _running = _syncOnce().whenComplete(() {
        _running = null;
      });
    }
    return _queued ??= running.then<void>((_) {}, onError: (Object _) {}).then((_) {
      _queued = null;
      return sync();
    });
  }

  Future<SyncReport> _syncOnce() async {
    try {
      final DateTime now = clock();
      final bool fullCheck = dailyCheckDue(
        lastCheck: await settingsStore.lastDailyCheck(),
        now: now,
      );
      final SyncReport report = await engine.run(
        foreground: _appOpen,
        askAbove: _plan.askAbove,
        webdavMax: _plan.webdavMax,
        ttls: (
          clipboard: Duration(seconds: _settings.clipboardTtlSeconds),
          item: Duration(seconds: _settings.sendTtlSeconds),
          uploadWait: Duration(seconds: _settings.uploadWaitSeconds),
        ),
        fullCheck: fullCheck,
      );
      _applyExpiryTimer(report.nextExpiry);
      if (fullCheck && report.stop == SyncStop.done) {
        await _maintainLinks();
        await settingsStore.saveDailyCheck(now);
      }
      _lastSync = (report: report, at: now);
      await _deliverer.resume();
      await _publishShareTargets();
      await shareFriends();
      return report;
    } finally {
      _changed();
    }
  }

  /// Freundesliste mit den eigenen Geräten abgleichen (F4).  WHY Fehler nur ins Protokoll: der
  /// Abruf der Gruppe darf daran nicht scheitern; der nächste Lauf versucht es erneut.
  Future<void> shareFriends() async {
    try {
      await friendSync.run();
      await deviceShare.offerAll();
    } on Exception catch (e, stack) {
      ErrorLog.record(e, stack, flow: 'freunde');
    }
    _changed();
  }

  /// Tägliche Pflege der Links (L10, L16).  WHY Fehler nur ins Protokoll: der Abruf der Gruppe darf
  /// nicht an der öffentlichen Website scheitern; am nächsten Tag wird erneut geprüft.
  Future<void> _maintainLinks() async {
    try {
      final LinkMaintenance? result = await links.maintain();
      if (result != null && result.tampered.isNotEmpty) {
        _notify(LinkTampered('link-tampered', count: result.tampered.length));
      }
    } on Exception catch (e, stack) {
      ErrorLog.record(e, stack, flow: 'link-pflege');
    }
  }

  // --- Soll und Ist ---

  /// Liest Einstellungen, Netz und „App offen" EINMAL und gleicht alles Laufende daran ab.
  /// Aufrufe laufen nacheinander.
  Future<void> reconcile() {
    final Future<void> result = _tail.then((_) => _reconcile());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _reconcile() async {
    if (_disposed) {
      return;
    }
    final RunPlan plan;
    try {
      final NetworkFacts network = await _readNetwork();
      _network = network;
      plan = runPlan(
        settings: _settings,
        network: network,
        policy: policy,
        platform: identity.platform,
        appOpen: _appOpen,
        closedAt: _closedAt,
        now: clock(),
      );
    } catch (e) {
      // WHY Port zu: ohne gültigen Plan ist unklar, ob das Netz noch vertraut ist (PLAN D27).
      Log.d(_tag, 'Abgleich gescheitert, Port zu: $e');
      await _applyServer(const <InternetAddress>[]);
      rethrow;
    }
    _plan = plan;
    _applyGraceTimer(plan.recheckAt);
    await _applyServer(plan.bindAddresses);
    _applyTimer(plan.pollEvery);
    if (plan.background != _background) {
      await port.applyBackground(plan.background);
      _background = plan.background;
    }
    await _publishShareTargets();
  }

  /// Netz der Plattform; ist es nicht lesbar, gilt „kein Netz".
  /// WHY: sonst bliebe der Port an den alten Adressen offen, vielleicht schon in einem fremden
  /// WLAN (PLAN D27: im Zweifel zu).
  Future<NetworkFacts> _readNetwork() async {
    try {
      return await port.network();
    } on Exception catch (e) {
      Log.d(_tag, 'Netz nicht lesbar, Port zu: $e');
      return NetworkFacts.none;
    }
  }

  Future<void> _applyServer(List<InternetAddress> addresses) async {
    final List<String> wanted = addresses.map((InternetAddress a) => a.address).toList();
    if (wanted.join(',') == _bound.join(',')) {
      return;
    }
    final DirectServer? running = _server;
    if (running != null) {
      // WHY nur umhängen: laufende Übertragungen bleiben offen (s. `DirectServer.rebind`).
      try {
        await running.rebind(addresses);
        _bound = wanted;
        return;
      } on SocketException catch (e) {
        Log.d(_tag, 'Empfang nicht umzuhängen, öffne neu: $e');
      }
      await running.close();
      _server = null;
      _bound = const <String>[];
    }
    if (addresses.isEmpty) {
      return;
    }
    try {
      final DirectServer server = await _startServer(addresses, _port);
      _server = server;
      _bound = wanted;
      _port = server.port;
    } on SocketException catch (e) {
      // Kein Direktempfang; Zustellung läuft über WebDAV.  Nächster Abgleich versucht es erneut.
      Log.d(_tag, 'Empfangs-Port nicht zu öffnen: $e');
    }
  }

  /// Probiert die Ports in [bindOrder]; der erste freie gilt (der echte steht im Adressbuch).
  Future<DirectServer> _startServer(List<InternetAddress> addresses, int last) async {
    Future<DirectServer> open(int port) => DirectServer.start(
      identity: identity,
      store: store,
      inbox: engine.inbox,
      policy: policy,
      conditions: () => (
        foreground: _appOpen,
        askAbove: _plan.askAbove,
        friendMaxBytes: _settings.directMaxBytes,
      ),
      onHello: discovery.onHello,
      bindAddresses: addresses,
      port: port,
      clock: clock,
      transfers: engine.transfers,
      pairing: friends.window,
      peers: peers,
    );
    final List<int> order = bindOrder(last: last, base: directPort);
    for (final int port in order.take(order.length - 1)) {
      try {
        return await open(port);
      } on SocketException catch (e) {
        Log.d(_tag, 'Port $port belegt: ${e.osError?.message}');
      }
    }
    return open(order.last);
  }

  /// Nach dem Nachlauf (PLAN D27) neu abgleichen; vorher läuft der Empfang wie bei offener App.
  void _applyGraceTimer(DateTime? at) {
    _graceTimer?.cancel();
    _graceTimer = switch (at) {
      null => null,
      final DateTime end => Timer(end.difference(clock()), () {
        if (!_disposed) {
          unawaited(reconcile());
        }
      }),
    };
  }

  /// Lauf zum nächsten Fristende eines eigenen Elements (`SyncReport.nextExpiry`).
  void _applyExpiryTimer(DateTime? at) {
    _expiryTimer?.cancel();
    _expiryTimer = switch (at) {
      null => null,
      final DateTime due => Timer(due.difference(clock()), () {
        if (!_disposed) {
          unawaited(sync());
        }
      }),
    };
  }

  void _applyTimer(Duration? every) {
    if (every == _pollEvery) {
      return;
    }
    _pollTimer?.cancel();
    _pollEvery = every;
    _pollTimer = every == null ? null : Timer.periodic(every, (_) => _tick());
  }

  /// [deviceId] ist eben erreichbar geworden: wartet ein Element nur auf den Direktweg zu ihm
  /// (Freund, PLAN D45 E8), gleich einen Lauf starten.
  void _onReached(String deviceId) {
    unawaited(
      _syncIfWaiting(deviceId)
          .catchError((Object e, StackTrace stack) => ErrorLog.record(e, stack, flow: 'abruf')),
    );
    unawaited(
      deviceShare
          .offer(deviceId)
          .catchError((Object e, StackTrace stack) => ErrorLog.record(e, stack, flow: 'freunde')),
    );
  }

  Future<void> _syncIfWaiting(String deviceId) async {
    final bool waits = (await store.outbox()).any((OutboxEntry e) => waitsForFriend(e, deviceId));
    if (waits && !_disposed) {
      await sync();
    }
  }

  /// Takt-Abruf: nur, wenn gerade keiner läuft.
  void _tick() {
    if (_running == null && !_disposed) {
      unawaited(
        sync().then<void>(
          (_) {},
          onError: (Object e, StackTrace stack) => ErrorLog.record(e, stack, flow: 'abruf'),
        ),
      );
    }
  }

  /// Vertraute Geräte (ohne das eigene) als Ziele im Teilen-Dialog (PLAN D34).
  Future<void> _publishShareTargets() async {
    final TrustState? trust = await store.trust();
    final List<ShareTarget> targets = <ShareTarget>[
      for (final TrustedDevice device in trust?.devices.values ?? const <TrustedDevice>[])
        if (device.id != identity.deviceId) ShareTarget(deviceId: device.id, name: device.name),
    ]..sort((ShareTarget a, ShareTarget b) => a.name.compareTo(b.name));
    final String signature = targets.map((ShareTarget t) => '${t.deviceId}:${t.name}').join('\n');
    if (signature != _shareTargets) {
      await port.setShareTargets(targets);
      _shareTargets = signature;
    }
  }

  // --- Ereignisse des Kerns ---

  void _onEvent(SyncEvent event) {
    switch (event) {
      case ItemReceived(:final InboxEntry entry):
        unawaited(_deliverer.deliver(entry).then((_) => _changed()));
      case ItemOffered(:final InboxEntry entry):
        unawaited(_deliverer.offered(entry));
      case IncomingDropped(:final InboxEntry entry):
        _deliverer.dropped(entry);
      case OutboxHeld(:final String itemId, :final HeldWay way):
        _notify(LargeWaiting(_heldKey(itemId), way: way));
      case DevicePending(:final DeviceRecord record):
        _notify(DeviceWaiting('device-${record.id}', name: record.name));
      case IncomingRejected() || OutboxFinished():
        break; // Steht im Verlauf.
    }
    _changed();
  }

  /// App offen → an die Oberfläche; sonst als Benachrichtigung ans System.
  void _notify(Notice notice) {
    if (_appOpen) {
      _notices.add(notice);
    } else {
      unawaited(port.showNotice(notice));
    }
  }

  void _cancelNotice(String key) => unawaited(port.cancelNotice(key));

  /// Für Dienste neben dem Knoten (Freunde): etwas Sichtbares hat sich geändert.
  void notifyChanged() => _changed();

  void _changed() {
    if (!_changes.isClosed) {
      _changes.add(null);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _pollTimer?.cancel();
    _graceTimer?.cancel();
    _expiryTimer?.cancel();
    // Wer noch auf einen Folgelauf wartet, bekommt den Fehler „beendet"; hier interessiert er nicht.
    _queued?.ignore();
    await _running?.then<void>((_) {}, onError: (Object _) {});
    for (final StreamSubscription<void> subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _tail;
    await _searching;
    friends.close();
    await _server?.close();
    _server = null;
    await discovery.settled();
    await engine.dispose();
    client.close();
    dav.close();
    await _notices.close();
    await _changes.close();
  }
}
