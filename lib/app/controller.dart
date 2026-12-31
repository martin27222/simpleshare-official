// WHAT: Ablaufsteuerung der App: Start, Einrichtung, Senden (Teilen-Ziel, Kachel, Knöpfe), Absichten des Systems – und der Stand, den die Oberfläche zeigt.
// WHY: ohne Widgets: dieselben Abläufe laufen auch ohne Fenster (Hintergrund-Abruf, Dienst) und sind so mit einem Plattform-Nachbau testbar.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/browser_exchange.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/way_details.dart';
import 'package:simpleshare/core/browser/browser_server.dart';
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/errors/logs.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/group/device_registry.dart';
import 'package:simpleshare/core/group/group_setup.dart' as setup;
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/link_account.dart';
import 'package:simpleshare/core/group/server_move.dart' as move;
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/publiclink/link_payload.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/core/publiclink/zip_writer.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';
import 'package:simpleshare/core/sync/progress.dart';

const String _tag = 'app';

enum AppPhase {
  starting,

  /// Gerät ist noch nicht eingerichtet.
  setup,
  ready,

  /// Start gescheitert (z. B. beschädigte Zustandsdatei); siehe `AppController.failure`.
  failed,
}

/// Kurze Rückmeldung an die Oberfläche.
sealed class UiMessage {
  const UiMessage();
}

final class ClipboardEmpty extends UiMessage {
  const ClipboardEmpty();
}

/// Dateien wurden gewählt, aber keine ließ sich übernehmen (Plattform lieferte eine leere Liste).
final class PickedFilesUnreadable extends UiMessage {
  const PickedFilesUnreadable();
}

/// Etwas wurde geteilt, bevor das Gerät eingerichtet war.
final class NotSetUp extends UiMessage {
  const NotSetUp();
}

final class ShowDevices extends UiMessage {
  const ShowDevices();
}

/// Speicherort für [itemId] (und dessen Stapel) erfragen.
final class ChoosePlace extends UiMessage {
  const ChoosePlace(this.itemId);

  final String itemId;
}

final class NoticeMessage extends UiMessage {
  const NoticeMessage(this.notice);

  final Notice notice;
}

/// Elemente in der Outbox, für die noch ein Empfänger gewählt werden muss (PLAN D6).
/// „Link für andere" ist nicht eingerichtet (Einstellungen).
/// Dateien über der Höchstgröße (PLAN D8) wurden nicht angenommen.
final class TooLarge extends UiMessage {
  const TooLarge(this.names, this.maxBytes);

  final List<String> names;
  final int maxBytes;
}

/// „Als ZIP senden“ (D43): das ZIP wäre größer als [maxBytes]; nichts gesendet.
final class ZipTooLarge extends UiMessage {
  const ZipTooLarge(this.maxBytes);

  final int maxBytes;
}

final class LinkNotSetUp extends UiMessage {
  const LinkNotSetUp();
}

/// Inhalt ist größer als die Warngrenze: Antwort mit [AppController.confirmLargeLink].
final class ConfirmLargeLink extends UiMessage {
  const ConfirmLargeLink({required this.name, required this.size});

  final String name;
  final int size;
}

/// Link ist hochgeladen und liegt in der Zwischenablage.
final class LinkReady extends UiMessage {
  const LinkReady(this.record);

  final LinkRecord record;
}

enum LinkFailure {
  /// Über 4 GiB bzw. über den Grenzen eines ZIP ohne zip64.
  tooLarge,

  /// Lesen, Packen oder Hochladen gescheitert.
  failed,
}

final class LinkFailed extends UiMessage {
  const LinkFailed(this.reason, {this.code});

  final LinkFailure reason;

  /// Fehlernummer im Fehlerprotokoll (UX E1); `null` bei [LinkFailure.tooLarge] (Eingabe, E3).
  final String? code;
}

/// Ein Link wird gebaut ([total] 0) bzw. hochgeladen ([done] von [total] Stücken).
class LinkJob {
  const LinkJob({required this.name, required this.done, required this.total});

  /// `null`, solange noch gepackt wird.
  final String? name;
  final int done;
  final int total;
}

class PendingSend {
  const PendingSend(this.itemIds, {required this.leaveAfter});

  final List<String> itemIds;

  /// Kam aus dem Teilen-Dialog oder der Kachel → danach zurück zur vorherigen App.
  final bool leaveAfter;
}

/// Was die Oberfläche zeigt – EIN Stand, zusammen gelesen.
class AppView {
  const AppView({
    required this.trust,
    required this.devices,
    required this.addresses,
    required this.inbox,
    required this.outbox,
    required this.history,
    required this.friends,
    required this.awaitingAcceptance,
  });

  final TrustState trust;

  /// Stand der Geräteliste vom Server; `null` = noch kein Abruf gelungen.
  final DeviceView? devices;
  final KnownAddresses addresses;
  final List<InboxEntry> inbox;
  final List<OutboxEntry> outbox;
  final List<HistoryEntry> history;

  /// Freunde ohne gemeinsame Gruppe (PLAN D45), in der Reihenfolge des Hinzufügens.
  final List<Friend> friends;

  /// Eingänge, die auf „Annehmen“ warten (Plan F_freunde E10).
  final Set<String> awaitingAcceptance;

  /// Name des Geräts [deviceId] in der Freundschaft [friendId]; `friendId` `null` = eigenes Gerät
  /// oder gekoppeltes Gerät eines Freundes (Empfänger).  `null` = unbekannt (z. B. entfernter
  /// Freund).  WHY Freundschaft mitgeben: ein Gerät kann zu zwei Freundschaften gehören (Fund 5).
  String? nameOf(String deviceId, String? friendId) => switch (friendId) {
    null =>
      trust.devices[deviceId]?.name ??
          friends.where((Friend f) => f.id == deviceId).firstOrNull?.device.name,
    final String id => friends.where((Friend f) => f.id == id).firstOrNull?.labelOf(deviceId),
  };
}

class AppController extends ChangeNotifier {
  /// Alle Parameter außer [platform] übergeben nur Tests.
  AppController({
    required this.platform,
    this.clock = systemClock,
    this.policy = const PeerPolicy(allowLoopback: false),
    this.directPort = config.directDefaultPort,
    this.chunkBytes = config.chunkBytes,
    this.kdf,
    this.linkHttp,
  });

  final AppPlatform platform;
  final Clock clock;
  final PeerPolicy policy;
  final int directPort;
  final int chunkBytes;
  final KdfParams? kdf;

  /// Nachbau der öffentlichen Website für „Link für andere".
  final http.Client Function()? linkHttp;

  // WHY nicht `final`: scheitert der erste Start nach dem Setzen, setzt „Neu laden" sie erneut.
  late LocalStore store;
  late SettingsStore settingsStore;
  final StreamController<UiMessage> _messages = StreamController<UiMessage>.broadcast();
  final List<StreamSubscription<void>> _subscriptions = <StreamSubscription<void>>[];

  /// Abos am laufenden Knoten.  WHY getrennt: beim Server-Wechsel (PLAN D41) endet nur der Knoten.
  final List<StreamSubscription<void>> _nodeSubscriptions = <StreamSubscription<void>>[];

  AppPhase _phase = AppPhase.starting;
  String? _failureCode;
  bool _opened = false;
  AppNode? _node;
  AppView? _view;
  PendingSend? _pendingSend;
  setup.CreatedGroup? _created;
  bool _appOpen = false;
  bool _refreshing = false;
  bool _refreshAgain = false;
  bool _closed = false;
  LinkJob? _linkJob;
  Completer<bool>? _linkConfirm;
  DateTime? _openSince;

  /// Läuft gerade ein Server-Wechsel ([_switchIdentity]); `null` = nein.
  Future<void>? _switching;

  AppPhase get phase => _phase;

  /// Fehlernummer des gescheiterten Starts (UX E1); nur in Phase `failed`.
  String? get failureCode => _failureCode;

  /// Nur in Phase `ready`.
  AppNode get node => _node ?? (throw StateError('Gerät ist nicht eingerichtet'));

  /// `null`, bis der erste Stand gelesen ist.
  AppView? get view => _view;

  PendingSend? get pendingSend => _pendingSend;

  /// Laufender Link; `null` = keiner.
  LinkJob? get linkJob => _linkJob;

  /// Laufende Übertragungen je Element (Fortschritt, Weg).
  Map<String, LiveTransfer> get transfers => node.engine.transfers.live;

  /// Seit wann die App ununterbrochen offen ist; `null` = gerade nicht offen.
  /// WHY: bei zugeklapptem Verlauf bleibt sichtbar, was seitdem fertig wurde.
  DateTime? get openSince => _openSince;

  /// Teilen-Dialog des Systems für einen Link (nur Android, PLAN_PUBLIC_LINKS L7).
  /// WHY nur Android: am Desktop genügt die Zwischenablage.
  bool get canShareLinks => platform.kind == DevicePlatform.android;

  /// Frisch erzeugter 7-Wort-Code: genau einmal zeigen, bis [codeNoted] (PLAN D2).
  String? get freshCode => _created?.code;

  Stream<UiMessage> get messages => _messages.stream;

  // --- Start ---

  Future<void> start() async {
    await _boot();
    await platform.ready();
  }

  /// Nach einem gescheiterten Start oder Server-Wechsel derselbe Start noch einmal (UX E2).
  Future<void> reload() async {
    if (_phase != AppPhase.failed) {
      return;
    }
    _phase = AppPhase.starting;
    _failureCode = null;
    _changed();
    await _boot();
  }

  Future<void> _boot() async {
    try {
      // WHY einmal: Abos und Hintergrund-Rückruf doppelt anzumelden hieße doppelte Abläufe.
      if (!_opened) {
        final Directory dir = await platform.dataDir();
        await attachLogs(dir);
        store = LocalStore(dir);
        // WHY schon beim Start leeren: Klartext (Text, ZIP) eines beendeten Laufs bliebe sonst
        // bis zum nächsten Link liegen.
        await _linkWorkDir();
        await _packWorkDir(clear: true);
        settingsStore = SettingsStore(dir, platform.kind);
        platform.onBackgroundSync(_backgroundSync);
        _subscriptions.add(platform.intents.listen((PlatformIntent i) => _guard(_onIntent(i))));
        _opened = true;
      }
      final Identity? identity = await Identity.load(platform.secrets);
      if (identity == null) {
        _phase = AppPhase.setup;
      } else {
        await _startNode(identity);
      }
    } on Object catch (e, stack) {
      // WHY auch `Error`: sonst bliebe die Phase nach „Neu laden" für immer `starting`.
      _failureCode = ErrorLog.record(e, stack, flow: 'start');
      _phase = AppPhase.failed;
    }
    _changed();
  }

  Future<void> _startNode(Identity identity) async {
    await ensureLinkAccount(platform.secrets, identity);
    final AppNode node = await AppNode.start(
      identity: identity,
      store: store,
      settingsStore: settingsStore,
      port: platform,
      secrets: platform.secrets,
      policy: policy,
      clock: clock,
      directPort: directPort,
      chunkBytes: chunkBytes,
      linkHttp: linkHttp,
    );
    _node = node;
    _nodeSubscriptions
      ..add(node.notices.listen((Notice n) => _say(NoticeMessage(n))))
      ..add(node.changes.listen((_) => _guard(_refresh())))
      // WHY auch neu lesen: Ende einer Übertragung ändert den gespeicherten Stand (zugestellt …).
      ..add(node.engine.transfers.changes.listen((_) => _guard(_refresh())));
    try {
      _phase = AppPhase.ready;
      await _refresh();
    } on Object {
      // WHY beenden: sonst liefe nach „Neu laden" ein zweiter Knoten (zwei Sync-Instanzen).
      for (final StreamSubscription<void> subscription in _nodeSubscriptions) {
        await subscription.cancel();
      }
      _nodeSubscriptions.clear();
      _node = null;
      _view = null;
      await node.dispose();
      rethrow;
    }
    _guard(node.setAppOpen(_appOpen));
  }

  /// Rückmeldung an die Oberfläche; nach dem Beenden hört niemand mehr zu.
  void _say(UiMessage message) {
    if (!_closed) {
      _messages.add(message);
    }
  }

  /// Meldet der Oberfläche einen neuen Stand.
  /// WHY prüfen: ein Ablauf, der beim Beenden noch läuft, darf danach nichts mehr melden.
  void _changed() {
    if (!_closed) {
      notifyListeners();
    }
  }

  /// Fehler eines Ablaufs, auf den niemand wartet, landen im Fehlerprotokoll (UX E2).
  void _guard(Future<void> work) => unawaited(
    work.then<void>(
      (_) {},
      onError: (Object e, StackTrace stack) => ErrorLog.record(e, stack, flow: 'hintergrund'),
    ),
  );

  /// Liest den Stand für die Oberfläche neu.  Überschneidende Wünsche ergeben einen Folgelauf.
  /// Freundesliste für die Ansicht.  Unlesbar → Fehlerprotokoll, leer.  WHY: ein kaputter Eintrag
  /// darf Eingang, Ausgang und Verlauf nicht mit ausblenden (UX E2).
  static Future<List<Friend>> _friendsOrEmpty(AppNode node) async {
    try {
      return await node.friends.all();
    } on FormatException catch (e, stack) {
      ErrorLog.record(e, stack, flow: 'AppController.friends');
      return const <Friend>[];
    }
  }

  Future<void> _refresh() async {
    final AppNode? node = _node;
    if (node == null) {
      return;
    }
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshAgain = false;
        // WHY je Durchlauf neu: beim Server-Wechsel ist der Knoten vom Anfang schon beendet.
        final AppNode? node = _node;
        if (node == null) {
          return;
        }
        _view = AppView(
          trust: await store.trust() ?? (throw StateError('Vertrauensliste fehlt')),
          devices: node.engine.lastDeviceView,
          addresses: await node.discovery.known(),
          inbox: await store.inbox(),
          outbox: await store.outbox(),
          history: await store.history(),
          friends: await _friendsOrEmpty(node),
          awaitingAcceptance: await node.awaitingAcceptance(),
        );
        _changed();
      } while (_refreshAgain);
    } finally {
      _refreshing = false;
    }
  }

  /// App bzw. Fenster ist sichtbar geworden oder verschwunden.
  Future<void> setAppOpen(bool open) async {
    _openSince = switch ((open, _appOpen)) {
      (false, _) => null,
      (true, false) => clock(),
      (true, true) => _openSince,
    };
    _appOpen = open;
    final AppNode? node = _node;
    if (node == null) {
      return;
    }
    await node.setAppOpen(open);
    if (!open && (await store.outbox()).isNotEmpty) {
      await platform.continueInBackground();
    }
  }

  Future<void> _backgroundSync() async {
    await _node?.sync();
  }

  // --- Einrichtung (PLAN §5.1, §5.2) ---

  /// Erstes Gerät: legt die Gruppe an.  Danach steht [freshCode] bereit.
  Future<void> createGroup({required WebDavAccount account, required String deviceName}) async {
    _created = await setup.createGroup(
      account: account,
      deviceName: deviceName,
      platform: platform.kind,
      store: store,
      secrets: platform.secrets,
      clock: clock,
      kdf: kdf,
    );
    _changed();
  }

  /// Gerät ohne Konto (Plan F_freunde E1, E2).  WHY kein Code-Schritt: niemand kann beitreten.
  /// WHY Tailscale-Hintergrund aus: der Schalter ist ohne Konto ausgeblendet (E3), Freunde laufen
  /// nie über Tailscale (E7) – ein verdeckt eingeschalteter Port wäre nur Angriffsfläche.
  Future<void> createLocalGroup({required String deviceName}) async {
    // WHY vor der Identität: erst sie macht das Gerät „eingerichtet“ (Abbruch dazwischen = neu).
    await settingsStore.save((await settingsStore.load()).copyWith(backgroundTailnet: false));
    final Identity identity = await setup.createLocalGroup(
      deviceName: deviceName,
      platform: platform.kind,
      store: store,
      secrets: platform.secrets,
      clock: clock,
    );
    await _finishSetup(identity);
  }

  /// Gerät hat einen echten Server (WebDAV).  `false` = ohne Konto: Links, Server und Abruf
  /// ausgeblendet (Plan F_freunde E3).
  bool get hasServer => !node.identity.localOnly;

  /// Nutzer hat den Code notiert → App starten.
  Future<void> codeNoted() async {
    final setup.CreatedGroup created = _created ?? (throw StateError('Kein neuer Code'));
    _created = null;
    await _finishSetup(created.identity);
  }

  /// Beitritt, Schritt 1: Code prüfen, Geräteliste zur Kontrolle holen.
  Future<setup.JoinPreview> beginJoin({required WebDavAccount account, required String code}) =>
      setup.beginJoin(account: account, code: code);

  /// Beitritt, Schritt 2: Nutzer hat die Geräteliste bestätigt.
  Future<void> completeJoin({
    required setup.JoinPreview preview,
    required String deviceName,
  }) async => _finishSetup(
    await setup.completeJoin(
      preview: preview,
      deviceName: deviceName,
      platform: platform.kind,
      store: store,
      secrets: platform.secrets,
      clock: clock,
    ),
  );

  Future<void> _finishSetup(Identity identity) async {
    await _startNode(identity);
    _changed();
    await platform.requestNotifications();
  }

  // --- Senden ---

  /// Der eine Eingang für alles, was gesendet werden soll (PLAN §4 „Regel").
  /// [viaSystem] = kam aus Teilen-Dialog oder Kachel (nicht aus der geöffneten App).
  Future<void> send(Shared shared, {required bool viaSystem, String? shortcutDeviceId}) async {
    // WHY warten: während des Server-Wechsels gibt es kurz keinen Knoten; das ist kein „nicht
    // eingerichtet" und darf die geteilten Dateien nicht verwerfen.
    await _switching;
    final AppNode? node = _node;
    if (node == null) {
      await _discardFiles(shared);
      _say(const NotSetUp());
      return;
    }
    final int maxBytes = node.settings.directMaxBytes;
    final ({Shared? rest, List<String> tooLarge}) screened = await dropTooLarge(shared, maxBytes);
    if (screened.tooLarge.isNotEmpty) {
      _say(TooLarge(screened.tooLarge, maxBytes));
    }
    final Shared? accepted = screened.rest;
    if (accepted == null) {
      // WHY zeigen: kam es aus dem Teilen-Dialog, sähe sonst niemand die Meldung.
      if (viaSystem) {
        await platform.showApp();
      }
      return;
    }
    // WHY prüfen: die Kennung kommt von außen (Absicht des Systems).
    final Map<String, TrustedDevice> trusted = (await store.trust())?.devices ?? const {};
    final bool known =
        shortcutDeviceId != null &&
        shortcutDeviceId != node.identity.deviceId &&
        trusted.containsKey(shortcutDeviceId);
    final SendTarget? target = presetTarget(
      accepted,
      node.settings,
      shortcutDeviceId: known ? shortcutDeviceId : null,
    );
    final List<String> ids = await enqueueShared(store, accepted, target: target, clock: clock);
    if (target == null) {
      _pendingSend = PendingSend(ids, leaveAfter: viaSystem);
      _changed();
      if (viaSystem) {
        await platform.showApp();
      }
      // PLAN D22: Suche beginnt mit dem Öffnen der Empfängerliste; niemand wartet darauf.
      _guard(node.searchDevices());
    } else {
      await _dispatch(ids.length, leaveAfter: viaSystem);
    }
  }

  Future<void> _discardFiles(Shared shared) async {
    if (shared case SharedFiles(:final List<IncomingFile> files)) {
      for (final IncomingFile file in files) {
        await File(file.path).delete();
      }
    }
  }

  /// Tipp in der Empfängerliste (PLAN D6); [zip] = Häkchen „Als ZIP senden“ (D43).
  Future<void> chooseRecipient(SendTarget target, {required bool zip}) async {
    // WHY Freund immer als ZIP: der Empfänger nimmt je Freund nur ein offenes Element an (D45).
    final bool toFriend = target is SendToFriend;
    final bool forceZip = toFriend && (_pendingSend?.itemIds.length ?? 0) > 1;
    final PendingSend? pending = await _takePending(zip: zip || forceZip, toFriend: toFriend);
    if (pending == null) {
      return;
    }
    for (final String id in pending.itemIds) {
      await chooseTarget(store, id, target);
    }
    await _dispatch(pending.itemIds.length, leaveAfter: pending.leaveAfter);
  }

  /// Übernimmt die offene Auswahl (PLAN D6), bei [zip] als EIN ZIP (D43).
  /// WHY sofort übernehmen: ein neues Teilen während des Packens bekommt eine eigene Liste und
  /// vermischt sich nicht mit dieser.  Zu groß → Meldung, die Auswahl kommt zurück (Liste öffnet
  /// sich erneut, ohne Häkchen sendbar); `null` = nichts weiter tun.
  /// [toFriend]: Grenze nur des Direktwegs (Links gibt es für Freunde nicht).
  Future<PendingSend?> _takePending({required bool zip, required bool toFriend}) async {
    final PendingSend pending = _pendingSend ?? (throw StateError('Nichts zu senden'));
    _pendingSend = null;
    _changed();
    if (!zip) {
      return pending;
    }
    final int maxBytes = toFriend
        ? node.settings.directMaxBytes
        : min(config.linkMaxBytes, node.settings.directMaxBytes);
    try {
      final String id = await packOutboxAsZip(
        store,
        pending.itemIds,
        maxBytes: maxBytes,
        workDir: await _packWorkDir(clear: false),
        clock: clock,
      );
      await _refresh(); // WHY: die Outbox zeigt sonst weiter die Einzeldateien.
      return PendingSend(<String>[id], leaveAfter: pending.leaveAfter);
    } on ZipTooLargeException {
      await _offerAgain(pending);
      _say(ZipTooLarge(maxBytes));
      return null;
    } on Object {
      await _offerAgain(pending);
      rethrow;
    }
  }

  /// Gibt eine übernommene Auswahl zurück.  Wartet inzwischen eine neue, gilt die neue (sie ist
  /// das, was der Nutzer zuletzt geteilt hat) und die alte wird verworfen.
  Future<void> _offerAgain(PendingSend pending) async {
    if (_pendingSend == null) {
      _pendingSend = pending;
      _changed();
    } else {
      await discardUnsent(store, pending.itemIds);
      await _refresh();
    }
  }

  /// Empfängerliste ohne Auswahl geschlossen.
  Future<void> cancelSend() async {
    final PendingSend? pending = _pendingSend;
    if (pending == null) {
      return;
    }
    _pendingSend = null;
    await discardUnsent(store, pending.itemIds);
    // WHY _refresh statt nur _changed: die Liste zeigte das verworfene Element sonst weiter als
    // „Wird vorbereitet", bis zufällig der nächste Lauf neu las.
    await _refresh();
    if (pending.leaveAfter) {
      await platform.leave();
    }
  }

  Future<void> _dispatch(int count, {required bool leaveAfter}) async {
    _changed();
    _guard(node.sync());
    if (leaveAfter) {
      await platform.leave();
    }
  }

  /// Knopf oder Kachel „Zwischenablage senden" (PLAN D28).
  Future<void> sendClipboard({required bool viaSystem}) async {
    final Shared? shared = await platform.readClipboard();
    if (shared == null) {
      _say(const ClipboardEmpty());
      return;
    }
    await send(shared, viaSystem: viaSystem);
  }

  /// Knopf „Datei senden".
  Future<void> pickAndSend() async {
    final List<IncomingFile>? files = await _pickFiles();
    if (files != null) {
      await send(SharedFiles(files), viaSystem: false);
    }
  }

  /// Dateiauswahl des Systems.  `null` = abgebrochen (still) oder nichts lesbar (gemeldet).
  /// WHY Meldung: sonst sah ein Fehler beim Übernehmen aus wie ein Knopf ohne Wirkung.
  Future<List<IncomingFile>?> _pickFiles() async {
    final List<IncomingFile>? files = await platform.pickFiles();
    if (files != null && files.isEmpty) {
      _say(const PickedFilesUnreadable());
      return null;
    }
    return files;
  }

  // --- Link für andere (PLAN_PUBLIC_LINKS) ---

  /// Empfängerliste: „Link für andere" statt eines Geräts.
  Future<void> shareAsLink({required bool zip}) async {
    final PendingSend? pending = await _takePending(zip: zip, toFriend: false);
    if (pending == null) {
      return;
    }
    // WHY Aufräumen erst danach: eine einzelne Datei wird direkt aus der Outbox hochgeladen.
    await _runLink(
      () => _linkContentOf(pending.itemIds),
      cleanup: () => discardUnsent(store, pending.itemIds),
    );
  }

  /// „Mit Person in der Nähe teilen" über deren Browser (PLAN D42).  Nur Android: macOS/Linux
  /// folgen als eigenes Paket (N10: Präfixlänge in Swift/C++, Schutzschicht „kein Web-Zugang").
  bool get canUseBrowser => platform.kind == DevicePlatform.android;

  /// „Mit Person in der Nähe teilen" (Empfangen).  Der Bildschirm startet und beendet die Sitzung.
  Future<BrowserExchange> browserReceive() async => BrowserExchange(
    platform: platform,
    policy: policy,
    page: await loadBrowserPage(),
    settings: node.settings,
    mode: const ReceiveMode(),
  );

  /// Empfängerliste → „Person in der Nähe".  Die Outbox-Elemente bleiben liegen, bis die
  /// Sitzung endet (der Server liest sie direkt), und werden dann verworfen.
  /// `null` = ZIP gescheitert (gemeldet, Liste öffnet sich erneut).
  Future<BrowserExchange?> browserSend({required bool zip}) async {
    final PendingSend? pending = await _takePending(zip: zip, toFriend: false);
    if (pending == null) {
      return null;
    }
    final ExchangeMode mode = switch (await _linkContentOf(pending.itemIds)) {
      LinkText(:final String text) => SendMode(files: const <OfferedFile>[], text: text),
      LinkFiles(:final List<LinkSource> sources) => SendMode(
        files: <OfferedFile>[
          for (final LinkSource s in sources)
            OfferedFile(path: s.path, name: s.name, size: await File(s.path).length()),
        ],
        text: null,
      ),
    };
    final BrowserExchange exchange = BrowserExchange(
      platform: platform,
      policy: policy,
      page: await loadBrowserPage(),
      settings: node.settings,
      mode: mode,
    );
    unawaited(exchange.ended.then((_) => discardUnsent(store, pending.itemIds)));
    return exchange;
  }

  /// „Meine Links" → „Dateien als Link".
  Future<void> linkFromPicker() async {
    final List<IncomingFile>? files = await _pickFiles();
    if (files == null) {
      return;
    }
    await _runLink(() async => _linkFiles(files), cleanup: () => _discardFiles(SharedFiles(files)));
  }

  /// „Meine Links" → „Zwischenablage als Link".
  Future<void> linkFromClipboard() async {
    final Shared? shared = await platform.readClipboard();
    switch (shared) {
      case null:
        _say(const ClipboardEmpty());
      case SharedText(:final String text):
        await _runLink(() async => LinkText(text), cleanup: () async {});
      case SharedFiles(:final List<IncomingFile> files):
        await _runLink(() async => _linkFiles(files), cleanup: () => _discardFiles(shared));
    }
  }

  /// Antwort auf [ConfirmLargeLink].
  void confirmLargeLink({required bool go}) {
    final Completer<bool> confirm = _linkConfirm ?? (throw StateError('Keine Rückfrage offen'));
    _linkConfirm = null;
    confirm.complete(go);
  }

  /// Gültige eigene Links, neueste zuerst (L8).
  Future<List<LinkRecord>> links() async =>
      (await node.links.records())
        ..sort((LinkRecord a, LinkRecord b) => b.createdAt.compareTo(a.createdAt));

  /// Wirft [LinkElsewhereException], wenn der Link unter der Adresse eines anderen Geräts liegt.
  Future<void> revokeLink(LinkRecord record) => node.links.revoke(record);

  /// Nur solche Links kann dieses Gerät widerrufen (Einstellungen gelten je Gerät).
  bool canRevoke(LinkRecord record) => node.links.isOwnSite(record);

  Future<void> copyLink(LinkRecord record) => platform.setClipboardText(record.link);

  Future<void> shareLink(LinkRecord record) => platform.shareText(record.link);

  /// Prüft eine noch nicht gespeicherte Einrichtung (L2) samt Link-Konto.
  Future<LinkProbe> probeLinkSettings(AppSettings candidate, WebDavAccount account) =>
      node.links.probe(candidate, account);

  /// Gespeichertes Link-Konto (PLAN D41).
  Future<WebDavAccount> linkAccount() => loadLinkAccount(platform.secrets);

  /// Link-Konto ändern.  Gilt ab dem nächsten Link-Vorgang, ohne Neustart.
  Future<void> setLinkAccount(WebDavAccount account) => saveLinkAccount(platform.secrets, account);

  static LinkFiles _linkFiles(List<IncomingFile> files) => LinkFiles(<LinkSource>[
    for (final IncomingFile f in files) LinkSource(path: f.path, name: f.name, mime: f.mime),
  ]);

  /// Outbox-Elemente als Inhalt eines Links bzw. der Browser-Seite: ein Text bleibt Text, sonst
  /// Dateien.
  Future<LinkContent> _linkContentOf(List<String> itemIds) async {
    final List<OutboxMeta> metas = <OutboxMeta>[
      for (final String id in itemIds)
        (await store.outboxEntry(id))?.meta ?? (throw StateError('Kein Outbox-Eintrag $id')),
    ];
    final OutboxMeta first = metas.first;
    final bool text =
        metas.length == 1 && (first.kind == ItemKind.text || first.kind == ItemKind.link);
    if (text) {
      return LinkText(utf8.decode(await store.outboxPayload(first.id).readAsBytes()));
    }
    return LinkFiles(<LinkSource>[
      for (final OutboxMeta m in metas)
        LinkSource(path: store.outboxPayload(m.id).path, name: m.name, mime: m.mime),
    ]);
  }

  /// Lesen → Packen → ggf. Rückfrage → Hochladen → Link in die Zwischenablage.  [cleanup] läuft
  /// immer.  WHY [content] als Funktion: auch ein Fehler beim Lesen läuft durch dasselbe Aufräumen.
  Future<void> _runLink(
    Future<LinkContent> Function() content, {
    required Future<void> Function() cleanup,
  }) async {
    if (_linkJob != null) {
      await cleanup();
      throw StateError('Es wird bereits ein Link erstellt');
    }
    if (!node.links.configured) {
      await cleanup();
      await _refresh();
      _say(const LinkNotSetUp());
      return;
    }
    _setLinkJob(const LinkJob(name: null, done: 0, total: 0));
    LinkPayload? payload;
    try {
      final LinkPayload prepared = payload = await node.links.prepare(
        await content(),
        await _linkWorkDir(),
      );
      if (prepared.size > node.settings.linkWarnBytes && !await _confirmLarge(prepared)) {
        return;
      }
      _setLinkJob(LinkJob(name: prepared.name, done: 0, total: 0));
      final LinkRecord record = await node.links.publish(
        prepared,
        progress: (int done, int total) =>
            _setLinkJob(LinkJob(name: prepared.name, done: done, total: total)),
      );
      await platform.setClipboardText(record.link);
      _say(LinkReady(record));
    } on ZipTooLargeException catch (e) {
      Log.d(_tag, 'Link zu groß: ${e.message}');
      _say(const LinkFailed(LinkFailure.tooLarge));
    } on Exception catch (e, stack) {
      _say(LinkFailed(LinkFailure.failed, code: ErrorLog.record(e, stack, flow: 'link')));
    } finally {
      await payload?.discard();
      await cleanup();
      _setLinkJob(null);
      await _refresh(); // WHY: [cleanup] kann die Outbox geändert haben.
    }
  }

  Future<bool> _confirmLarge(LinkPayload payload) {
    final Completer<bool> confirm = _linkConfirm = Completer<bool>();
    _say(ConfirmLargeLink(name: payload.name, size: payload.size));
    return confirm.future;
  }

  void _setLinkJob(LinkJob? job) {
    _linkJob = job;
    _changed();
  }

  /// Ort für „Als ZIP senden“ (D43) vor dem Einreihen (unter `store.root`: dasselbe Dateisystem
  /// wie die Outbox, das ZIP wird dorthin nur umbenannt); beim Start geleert (Reste eines beendeten
  /// Laufs), danach nicht.  WHY nicht je Aufruf leeren: zwei Listen können nacheinander packen,
  /// ohne aufeinander zu warten; jedes ZIP hat einen eigenen Namen und löscht sich selbst.
  Future<Directory> _packWorkDir({required bool clear}) async {
    final Directory dir = Directory(p.join(store.root.path, 'packwork'));
    if (clear && await dir.exists()) {
      await dir.delete(recursive: true);
    }
    return dir.create(recursive: true);
  }

  /// Ort für ZIP und Text vor dem Hochladen; liegt bei den App-Daten (nicht im Cache, den das
  /// System mitten im Hochladen leeren dürfte).  Wird jedes Mal geleert.
  /// WHY: Reste eines abgebrochenen Laufs (App beendet) räumt sonst niemand weg; es läuft
  /// höchstens ein Link zugleich (`_linkJob`).
  Future<Directory> _linkWorkDir() async {
    final Directory dir = Directory(p.join(store.root.path, 'linkwork'));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    return dir.create(recursive: true);
  }

  // --- Absichten des Systems ---

  Future<void> _onIntent(PlatformIntent intent) async {
    switch (intent) {
      case ShareIntent(:final Shared shared, :final String? shortcutDeviceId):
        await send(shared, viaSystem: true, shortcutDeviceId: shortcutDeviceId);
      case ClipboardIntent():
        await sendClipboard(viaSystem: true);
      case NoticeIntent(action: NoticeAction.copy, :final String? itemId):
        if (itemId != null && isValidId(itemId)) {
          await _node?.copyNow(itemId);
          await platform.leave();
        }
      case NoticeIntent(action: NoticeAction.choosePlace, :final String? itemId):
        if (itemId != null && isValidId(itemId)) {
          _say(ChoosePlace(itemId));
        }
      case NoticeIntent(action: NoticeAction.devices):
        _say(const ShowDevices());
      case NoticeIntent(action: NoticeAction.open):
        break; // Öffnen genügt.
    }
  }

  // --- Server-Umzug (PLAN D41) ---

  /// Zieht die Gruppe auf [target] um und wechselt danach selbst dorthin.
  Future<void> moveServer(WebDavAccount target) async {
    await node.sync(); // WHY: frischer Stand von Geräteliste und Zulassung.
    final move.MoveContext context = await _moveContext();
    await _switchIdentity(await move.moveGroup(context: context, target: target, clock: clock));
  }

  /// Folgt einem Umzug, den ein anderes Gerät angekündigt hat (`DeviceView.moved`).
  Future<void> followServerMove(WebDavAccount target) async {
    await node.sync(); // WHY: letzter Abruf vom alten Server, falls dort noch etwas liegt.
    final move.MoveContext context = await _moveContext();
    await _switchIdentity(await move.followMove(context: context, target: target, clock: clock));
  }

  Future<move.MoveContext> _moveContext() async {
    final AppNode node = this.node;
    final TrustState trust = await store.trust() ?? (throw StateError('Vertrauensliste fehlt'));
    return move.MoveContext(
      identity: node.identity,
      trustedKeys: <String, Uint8List>{
        for (final TrustedDevice d in trust.devices.values) d.id: d.publicKey,
      },
      selfApproved: node.engine.lastDeviceView?.selfApproved ?? false,
      openOutbox: () async => (await store.outbox()).length,
    );
  }

  /// Speichert [next] und startet den Knoten damit neu.  WHY neu starten: Sync, Direktweg und
  /// Finden lesen die Identität einmal beim Start; so gibt es keinen Stand mit zwei Servern.
  /// WHY zuerst speichern: scheitert der Neustart, startet die App beim nächsten Mal richtig.
  /// Scheitert der Neustart, steht die App auf `failed` und der Fehler geht an den Aufrufer.
  Future<void> _switchIdentity(Identity next) async {
    final Completer<void> done = Completer<void>();
    _switching = done.future;
    try {
      await next.save(platform.secrets);
      final AppNode old = node;
      _node = null;
      _view = null;
      // WHY Phase: die Oberfläche greift sonst auf den beendeten Knoten zu.
      _phase = AppPhase.starting;
      _changed();
      for (final StreamSubscription<void> subscription in _nodeSubscriptions) {
        await subscription.cancel();
      }
      _nodeSubscriptions.clear();
      await old.dispose();
      await _startNode(next);
    } on Exception catch (e, stack) {
      _failureCode = ErrorLog.record(e, stack, flow: 'server-wechsel');
      _phase = AppPhase.failed;
      rethrow;
    } finally {
      _switching = null;
      done.complete();
      _changed();
    }
  }

  // --- Geräte (PLAN D3) ---

  Future<void> approveDevice(DeviceRecord shown) async {
    await node.engine.approveDevice(shown);
    await node.sync();
  }

  Future<void> blockDevice(String deviceId) async {
    await node.engine.blockDevice(deviceId);
    await node.sync();
  }

  // --- Knöpfe der Oberfläche ---

  /// Abruf von Hand; aktualisiert danach den Stand (auch „letzter Abruf").
  Future<void> syncNow() async {
    await node.sync();
    await _refresh();
  }

  Future<void> updateSettings(AppSettings settings) async {
    await node.updateSettings(settings);
    _changed();
  }

  /// Ordnerauswahl, die im zuletzt gewählten Ordner startet.  `null` = abgebrochen.
  Future<PickedFolder?> _pickFolder() {
    final AppSettings s = node.settings;
    return platform.pickFolder(initial: s.lastFolder ?? s.targetFolder);
  }

  /// Eigenen Zielordner wählen (PLAN D11).  Abgebrochen = unverändert, Ergebnis `false`.
  Future<bool> chooseTargetFolder() async {
    final PickedFolder? picked = await _pickFolder();
    if (picked == null) {
      return false;
    }
    await updateSettings(
      node.settings.copyWith(targetFolder: () => picked.folder, lastFolder: () => picked.folder),
    );
    return true;
  }

  /// Speicherort für [place] in den Einstellungen setzen.  „Eigener Ordner" ohne gewählten Ordner
  /// fragt erst nach einem; abgebrochen = unverändert.
  Future<void> setSavePlace(SavePlace place, {required bool media}) async {
    if (place == SavePlace.folder && node.settings.targetFolder == null) {
      if (!await chooseTargetFolder()) {
        return;
      }
    }
    final AppSettings s = node.settings;
    await updateSettings(media ? s.copyWith(mediaPlace: place) : s.copyWith(filePlace: place));
  }

  /// Abfrage beim Empfang: gewählten Ort ausführen.  Ein eigener Ordner wird der „zuletzt
  /// gewählte".
  Future<void> saveChosen(String itemId, SaveTarget target) async {
    if (target case SaveToFolder(:final String folder)) {
      await updateSettings(node.settings.copyWith(lastFolder: () => folder));
    }
    await node.saveChosen(itemId, target);
    await _refresh();
  }

  /// Abfrage beim Empfang: „Anderer Ordner…".  Abgebrochen = Element wartet weiter.
  Future<void> saveInOtherFolder(String itemId) async {
    final PickedFolder? picked = await _pickFolder();
    if (picked != null) {
      await saveChosen(itemId, SaveToFolder(picked.folder));
    }
  }

  /// Alle Wege zu allen Geräten neu prüfen (Knopf oben rechts) und den Stand neu lesen.
  Future<void> checkAll() async {
    await node.checkAll();
    await _refresh();
  }

  /// Einen Weg zu einem Gerät neu prüfen (Knopf je Zeile).
  Future<void> checkWay(String deviceId, Way way) async {
    await node.checkWay(deviceId, way);
    await _refresh();
  }

  /// Eingabe in der Detailansicht eines direkten Wegs: Adresse eintragen und prüfen, oder
  /// Bereich `a.b.c.*` durchsuchen.  Entschieden wird in [planAddressInput].
  Future<AddressOutcome> enterAddress(String deviceId, AddressKind way, String text) async {
    final AddressOutcome outcome = switch (planAddressInput(text, way, policy)) {
      Reject(:final RejectReason reason) => AddressRejected(reason),
      AddFixed(:final String ip) => await _addFixed(deviceId, ip, way),
      SearchRange(:final AddressRange range) => switch (await node.searchRange(deviceId, range)) {
        null => RangeEmpty(range),
        final String ip => RangeFound(ip),
      },
    };
    await _refresh();
    return outcome;
  }

  Future<AddressOutcome> _addFixed(String deviceId, String ip, AddressKind way) async {
    final List<String> fixed = (await node.discovery.known()).of(deviceId).fixed;
    await node.discovery.setFixedAddresses(deviceId, <String>{...fixed, ip}.toList());
    await node.checkWay(deviceId, Way.direct(way));
    return AddressAdded(ip);
  }

  /// Feste Adressen eines Geräts (PLAN D23).  Wirft `FormatException` bei unerlaubter Adresse.
  Future<void> setFixedAddresses(String deviceId, List<String> ips) async {
    await node.discovery.setFixedAddresses(deviceId, ips);
    await _refresh();
  }

  @override
  void dispose() {
    _closed = true;
    // WHY: ein wartender Link räumt sonst nie auf.
    _linkConfirm?.complete(false);
    _linkConfirm = null;
    for (final StreamSubscription<void> subscription in <StreamSubscription<void>>[
      ..._subscriptions,
      ..._nodeSubscriptions,
    ]) {
      unawaited(subscription.cancel());
    }
    unawaited(_messages.close());
    super.dispose();
  }

  /// Beendet auch den Knoten (Tests; die App selbst läuft bis zum Prozessende).
  Future<void> shutdown() async {
    if (_closed) {
      return;
    }
    final AppNode? node = _node;
    _node = null;
    dispose();
    await node?.dispose();
  }
}
