// WHAT: Die EINE Stelle, an der der Sync entscheidet: Zustand rein → Schritte raus (PLAN §4).
// WHY: rein (kein Netz, keine Platte, keine Uhr): jede Regel aus PROTOCOL §5 und PLAN D9/D11/D18/D19/D29 ist als Tabelle testbar; Ausführer und Direkt-Server führen nur aus.

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/actions.dart';
import 'package:simpleshare/core/sync/snapshot.dart';

enum CleanupVerdict { keep, deleteChunks, deleteFolder }

/// Frist eines Elements: eigene `ttlSec`, höchstens aber die allgemeine Höchstdauer.
/// WHY Deckel: ein Manifest darf sich keine längere Liegezeit ausstellen.
Duration itemLifetime(Manifest manifest) {
  final int? ttlSec = manifest.ttlSec;
  if (ttlSec == null) {
    return config.itemMaxAge;
  }
  final Duration ttl = Duration(seconds: ttlSec);
  return ttl < config.itemMaxAge ? ttl : config.itemMaxAge;
}

/// Eingestellte Fristen beim Senden (Einstellungen).
typedef SendTtls = ({Duration clipboard, Duration item, Duration uploadWait});

/// Frist, die ein neues Element ins Manifest bekommt.  Zwischenablage an mehrere Geräte: kurz;
/// Dateien und alles an genau ein Gerät: [SendTtls.item].
/// WHY gezielt länger (Nutzer, 2026-12-06): wer ein Gerät auswählt, will, dass es ankommt.
Duration sendTtl({required bool clipboard, required int recipients, required SendTtls ttls}) =>
    clipboard && recipients != 1 ? ttls.clipboard : ttls.item;

/// Wie lange ein Element ab `createdAt` auf seinen Upload warten darf; [fileWait] = Einstellung
/// (beim Sender) bzw. [config.uploadWaitMax] (beim Empfänger, der sie nicht kennt).  Die
/// Abholfrist ([itemLifetime]) beginnt erst danach, beim Commit (Zeitstempel von `manifest.bin`).
/// WHY getrennt von der Abholfrist: ein langsamer Upload oder Warten auf WLAN (D9) soll die
/// Abholzeit nicht aufbrauchen.  Zwischenablage kurz: veraltete Zwischenablage ist nutzlos.
Duration uploadWindow(Manifest manifest, {required Duration fileWait}) =>
    manifest.clipboard ? itemLifetime(manifest) : fileWait;

/// Höchstalter ab dem signierten `createdAt`, bis zu dem ein Empfänger das Element annimmt:
/// Warten + Abholfrist, gedeckelt auf [config.itemMaxAge].
/// WHY Deckel: zusammen mit der Uhr-Toleranz bleibt das unter der Dauer der „gesehen"-Liste
/// (PROTOCOL §5 Punkt 6).  Folge: bei 7 Tagen Abholfrist bleibt nach Warten nur der Rest.
Duration signedLifetime(Manifest manifest) {
  final Duration total =
      uploadWindow(manifest, fileWait: config.uploadWaitMax) + itemLifetime(manifest);
  return total < config.itemMaxAge ? total : config.itemMaxAge;
}

/// Frühester Zeitpunkt, zu dem ein eigenes Element verfallen kann (lokale Uhr).  Vor dem
/// Upload: Ende des Wartens.  Danach: Abholfrist, geschätzt ab `createdAt`.
/// WHY Schätzung: der Commit-Zeitpunkt ist lokal nicht gespeichert; sie liegt so höchstens um
/// die Upload-Dauer zu früh, danach prüft [config.expiryRecheck] nach.
DateTime _expiryEstimate(OutboxState state, Duration fileWait) => state.manifest.createdAt.add(
  state.committed ? itemLifetime(state.manifest) : uploadWindow(state.manifest, fileWait: fileWait),
);

/// Wann der nächste Lauf ein eigenes Element verfallen lassen kann.  `null` = keins wartet.
/// WHY: ohne Abruf-Takt (Standard) liefe nach dem Fristende sonst kein Lauf, und das Element
/// bliebe in der Liste.  Schon vorbei (Server-Uhr entscheidet noch) → in [config.expiryRecheck].
DateTime? nextExpiry(SyncSnapshot s) {
  final Iterable<DateTime> due = s.outbox
      .map((OutboxEntry e) => e.state)
      .whereType<OutboxState>()
      .map((OutboxState st) => _expiryEstimate(st, s.uploadWait))
      .map((DateTime at) => at.isAfter(s.localNow) ? at : s.localNow.add(config.expiryRecheck));
  return due.isEmpty ? null : due.reduce((DateTime a, DateTime b) => b.isBefore(a) ? b : a);
}

/// Aufräum-Regeln für ein Element auf dem Server (PROTOCOL §5 „Aufräumen").
/// Gilt für jedes Gerät gleich und ist beliebig oft wiederholbar.
CleanupVerdict cleanupVerdict(
  RemoteItem item, {
  required DateTime serverNow,
  required String selfId,
}) {
  bool olderThan(DateTime? time, Duration age) => time != null && serverNow.difference(time) > age;

  if (item.status == ManifestStatus.missing) {
    // Abgebrochener Upload.
    return olderThan(item.lastActivity, config.abandonedUploadAge)
        ? CleanupVerdict.deleteFolder
        : CleanupVerdict.keep;
  }
  if (olderThan(item.manifestModified, config.itemMaxAge)) {
    return CleanupVerdict.deleteFolder;
  }
  final Manifest? manifest = item.manifest;
  if (manifest == null) {
    // Nicht lesbar → Empfänger und Frist unbekannt; nur die Höchstdauer oben greift.
    return CleanupVerdict.keep;
  }
  if (olderThan(item.manifestModified, itemLifetime(manifest))) {
    return CleanupVerdict.deleteFolder;
  }
  if (!manifest.recipients.every(item.acks.containsKey)) {
    return CleanupVerdict.keep;
  }
  // Alle Empfänger haben bestätigt.
  final List<DateTime> ackTimes = manifest.recipients
      .map((String r) => item.acks[r])
      .nonNulls
      .toList();
  final bool allAcksOld =
      ackTimes.length == manifest.recipients.length &&
      ackTimes.every((DateTime t) => olderThan(t, config.ackRetention));
  if (allAcksOld) {
    return CleanupVerdict.deleteFolder;
  }
  return item.chunks.isNotEmpty && manifest.recipients.contains(selfId)
      ? CleanupVerdict.deleteChunks
      : CleanupVerdict.keep;
}

class _Planned {
  const _Planned(this.action, this.size, this.order);

  final SyncAction action;
  final int size;
  final int order;

  /// 1 = Wissen holen, 2 = kleine Schritte, 3 = Übertragungen (kleine zuerst).
  int get rank => switch (action) {
    FetchListing() || RefreshDevices() => 0,
    FetchItemDetail() => 1,
    DownloadItem() || UploadItem() || SendDirect() => 3,
    _ => 2,
  };

  static int compare(_Planned a, _Planned b) {
    if (a.rank != b.rank) {
      return a.rank.compareTo(b.rank);
    }
    // WHY nach Größe: ein Text (2-min-Frist) soll nicht hinter einem Video warten.
    final int bySize = a.rank == 3 ? a.size.compareTo(b.size) : 0;
    return bySize != 0 ? bySize : a.order.compareTo(b.order);
  }
}

/// Liefert die nächsten Schritte, höchstens einen je Element.  Leer = nichts zu tun.
List<SyncAction> decide(SyncSnapshot s) {
  // WHY `null` ohne Server: der zuletzt gelesene Stand gilt dann nicht mehr; es bleiben nur
  // Schritte, die keinen Server brauchen (vorbereiten, direkt senden – „lokal zuerst").
  final Map<String, DateTime?>? remote = s.serverReachable ? s.remoteItems : null;
  if (s.serverReachable) {
    if (remote == null) {
      return const <SyncAction>[FetchListing()];
    }
    if (!s.devicesChecked) {
      // WHY vor den Elementen: die Manifest-Prüfung braucht die aktuelle Vertrauensliste.
      return const <SyncAction>[RefreshDevices()];
    }
  }
  final List<_Planned> planned = <_Planned>[];
  void plan(SyncAction? action, int size) {
    if (action != null) {
      planned.add(_Planned(action, size, planned.length));
    }
  }

  final Set<String> outboxIds = s.outbox.map((OutboxEntry o) => o.meta.id).toSet();
  final Map<String, InboxEntry> inboxById = <String, InboxEntry>{
    for (final InboxEntry e in s.inbox) e.itemId: e,
  };
  for (final OutboxEntry entry in s.outbox) {
    if (!s.skipped.contains(entry.meta.id)) {
      plan(_decideOutbox(entry, s, remote), entry.state?.manifest.size ?? 0);
    }
  }
  if (remote != null) {
    for (final String id in remote.keys) {
      if (!outboxIds.contains(id) && !s.skipped.contains(id)) {
        plan(_decideRemote(id, inboxById[id], s, remote), s.details[id]?.manifest?.size ?? 0);
      }
    }
    for (final InboxEntry entry in s.inbox) {
      if (!remote.containsKey(entry.itemId) && !s.skipped.contains(entry.itemId)) {
        plan(_decideVanished(entry, s.localNow, s.friendships), 0);
      }
    }
  }
  planned.sort(_Planned.compare);
  return planned.map((_Planned p) => p.action).toList();
}

/// PLAN D9: ohne WLAN über der Größengrenze erst nach Rückfrage – auf Tailnet und WebDAV, nie
/// im WLAN.  [askAbove] `null` = keine Grenze.  [via] `null` = WebDAV.
bool overSizeLimit(Manifest manifest, {required int? askAbove, required AddressKind? via}) =>
    askAbove != null && via != AddressKind.lan && manifest.size > askAbove;

/// PLAN D8: Elemente über [webdavMax] gehen nie auf WebDAV, nur direkt.
bool fitsWebdav(Manifest manifest, int webdavMax) => manifest.size <= webdavMax;

/// Eigenes Element wartet auf einen direkten Weg, weil es für WebDAV zu groß ist.
bool waitsForDirect(OutboxState state, int webdavMax) =>
    !state.committed && !state.allDone && !fitsWebdav(state.manifest, webdavMax);

/// Weg, über den ein wartendes großes Element nach „trotzdem senden" ginge.
enum HeldWay { tailnet, webdav }

/// Eigene Elemente, die nur wegen der Größengrenze warten (PLAN D9) → Weg für die Rückfrage.
Map<String, HeldWay> heldForSize(SyncSnapshot s) => <String, HeldWay>{
  for (final OutboxEntry entry in s.outbox)
    if (_heldWay(entry, s) case final HeldWay way) entry.meta.id: way,
};

HeldWay? _heldWay(OutboxEntry entry, SyncSnapshot s) {
  final OutboxState? state = entry.state;
  final bool waiting =
      state != null &&
      entry.meta.target != null &&
      _viaServer(entry) &&
      !entry.meta.largeApproved &&
      !state.committed &&
      !state.allDone &&
      overSizeLimit(state.manifest, askAbove: s.askAbove, via: null) &&
      // WHY: ist ein Empfänger im WLAN erreichbar, läuft gerade etwas → noch nicht fragen.
      _directStep(state, s, askAbove: s.askAbove) == null;
  if (!waiting) {
    return null;
  }
  // Ohne Grenze bliebe nur Tailscale (WLAN hätte oben schon gegriffen) oder WebDAV.
  if (_directStep(state, s, askAbove: null) != null) {
    return HeldWay.tailnet;
  }
  // Zu groß für WebDAV: „trotzdem senden" hülfe nicht, es wartet auf einen direkten Weg.
  return fitsWebdav(state.manifest, s.webdavMax) ? HeldWay.webdav : null;
}

/// Reihenfolge der direkten Wege (PLAN D19).  Danach bleibt WebDAV.
const List<AddressKind> _routeOrder = <AddressKind>[AddressKind.lan, AddressKind.tailnet];

/// Direkte Wege, die zu [deviceId] überhaupt zählen: zu Freunden nur WLAN (Plan F_freunde E7).
/// WHY auch hier, obwohl das Finden für Freunde nur WLAN-Adressen prüft: zweite Schranke.
List<AddressKind> _routeKinds(String deviceId, SyncSnapshot s) =>
    s.friendIds.contains(deviceId) ? const <AddressKind>[AddressKind.lan] : _routeOrder;

/// Darf dieses Element über WebDAV gehen?  An Freunde nie (Plan F_freunde E7); sie warten auf
/// den Direktweg bis zum Ende der Wartefrist (E8).
bool _viaServer(OutboxEntry entry) => entry.meta.target is! SendToFriend;

/// Wartet [entry] noch darauf, den Freund [friendId] direkt zu erreichen?
bool waitsForFriend(OutboxEntry entry, String friendId) => switch (entry.meta.target) {
  SendToFriend(friendId: final String id) =>
    id == friendId && !entry.meta.cancelled && !(entry.state?.allDone ?? false),
  _ => false,
};

/// Wegwahl für einen Empfänger: erster direkter Weg, der erreichbar, in diesem Lauf noch
/// nicht gescheitert und für die Größe erlaubt ist.  `null` = WebDAV.
/// [askAbove] = Größengrenze für dieses Element (`null` nach „trotzdem senden").
DirectRoute? chooseRoute(
  Manifest manifest,
  String deviceId,
  SyncSnapshot s, {
  required int? askAbove,
}) {
  if (s.directRefused.contains((itemId: manifest.itemId, deviceId: deviceId))) {
    return null;
  }
  final List<DirectRoute> reachable = s.routes[deviceId] ?? const <DirectRoute>[];
  return _routeKinds(deviceId, s)
      .where(
        (AddressKind kind) =>
            !s.directFailed.contains((itemId: manifest.itemId, deviceId: deviceId, kind: kind)) &&
            !overSizeLimit(manifest, askAbove: askAbove, via: kind),
      )
      .expand((AddressKind kind) => reachable.where((DirectRoute r) => r.kind == kind).take(1))
      .firstOrNull;
}

/// Nächster direkter Schritt: der erste noch offene Empfänger mit direktem Weg.
SendDirect? _directStep(OutboxState state, SyncSnapshot s, {required int? askAbove}) {
  final Manifest manifest = state.manifest;
  for (final String recipient in manifest.recipients) {
    final DirectRoute? route = state.isDone(recipient)
        ? null
        : chooseRoute(manifest, recipient, s, askAbove: askAbove);
    if (route != null) {
      return SendDirect(manifest.itemId, recipient, route);
    }
  }
  return null;
}

/// Nächste Wiederholungsrunde: ein offener Empfänger, dessen direkter Weg in diesem Lauf
/// scheiterte und für den gerade keiner offen ist.  `null` = Runden aufgebraucht oder nie
/// gescheitert → wie bisher (WebDAV bzw. warten, D8).
RetryDirect? _retryStep(OutboxState state, SyncSnapshot s, {required int? askAbove}) {
  final Manifest manifest = state.manifest;
  for (final String recipient in manifest.recipients) {
    final DirectTarget target = (itemId: manifest.itemId, deviceId: recipient);
    final bool failed = s.directFailed.any(
      (DirectFailure f) => f.itemId == target.itemId && f.deviceId == recipient,
    );
    final int rounds = s.directRetries[target] ?? 0;
    if (!state.isDone(recipient) &&
        failed &&
        !s.directRefused.contains(target) &&
        rounds < config.directRetryPauses.length &&
        chooseRoute(manifest, recipient, s, askAbove: askAbove) == null) {
      return RetryDirect(manifest.itemId, recipient, config.directRetryPauses[rounds]);
    }
  }
  return null;
}

/// Größengrenze für dieses Element: nach „trotzdem senden" keine (PLAN D9).
int? _askAboveFor(OutboxEntry entry, SyncSnapshot s) =>
    entry.meta.largeApproved ? null : s.askAbove;

/// Kann es überhaupt schneller gehen als über [current]?  (Auf dem besten Weg nie.)
bool canBeFaster(AddressKind current) => _routeOrder.indexOf(current) > 0;

/// Laufende Direkt-Übertragung an [deviceId] über [current]: gibt es jetzt einen Weg, der in
/// der Reihenfolge (PLAN D19) davor liegt?  → an der nächsten Chunk-Grenze wechseln (D38).
bool fasterDirectRoute(
  OutboxEntry entry,
  SyncSnapshot s, {
  required String deviceId,
  required AddressKind current,
}) {
  if (s.upgradeFailed.contains((itemId: entry.meta.id, deviceId: deviceId))) {
    return false;
  }
  final DirectRoute? best = chooseRoute(
    entry.state!.manifest,
    deviceId,
    s,
    askAbove: _askAboveFor(entry, s),
  );
  return best != null && _routeOrder.indexOf(best.kind) < _routeOrder.indexOf(current);
}

/// Laufender WebDAV-Upload: erreicht der Direktweg jetzt JEDEN offenen Empfänger?  → Upload
/// an der nächsten Chunk-Grenze anhalten, direkt weiter (D38).  WHY alle: holt auch nur einer
/// vom Server, braucht es den Upload ohnehin.
bool directReachesAll(OutboxEntry entry, SyncSnapshot s) {
  final OutboxState state = entry.state!;
  final Iterable<String> open = state.manifest.recipients.where((String d) => !state.isDone(d));
  return open.isNotEmpty &&
      open.every(
        (String d) =>
            !s.upgradeFailed.contains((itemId: entry.meta.id, deviceId: d)) &&
            chooseRoute(state.manifest, d, s, askAbove: _askAboveFor(entry, s)) != null,
      );
}

/// Welche bekannten Wege eine Prüfung auf einen schnelleren Weg neu fragen soll: gerade nicht
/// frische, die vor [current] liegen (`null` = WebDAV, dann jeder direkte).
List<DirectRoute> upgradeCandidates({
  required List<DirectRoute> known,
  required List<DirectRoute> fresh,
  required AddressKind? current,
}) => known
    .where(
      (DirectRoute r) =>
          !fresh.contains(r) &&
          (current == null || _routeOrder.indexOf(r.kind) < _routeOrder.indexOf(current)),
    )
    .toList();

/// Ein eigenes, ausgehendes Element.  [remote] `null` = Server gerade nicht erreichbar.
SyncAction? _decideOutbox(OutboxEntry entry, SyncSnapshot s, Map<String, DateTime?>? remote) {
  final String id = entry.meta.id;
  final OutboxState? state = entry.state;
  // WHY `false` ohne Server: Reste eines abgebrochenen Uploads räumt die 24-h-Regel ab.
  final bool onServer = remote?.containsKey(id) ?? false;
  if (state != null && state.allDone) {
    // WHY vor dem Abbruch: kam das Element trotz „X" noch überall an, stimmt „angekommen".
    // „Angekommen", sobald einer bestätigt hat: Absagen der übrigen zeigt der Verlauf nicht
    // einzeln; nur wenn ALLE abgesagt haben, ist das Element nirgends angekommen.
    final HistoryOutcome outcome = state.delivered.isEmpty
        ? HistoryOutcome.cancelledByPeer
        : HistoryOutcome.delivered;
    return FinishOutbox(id, outcome, deleteRemote: onServer);
  }
  if (entry.meta.cancelled) {
    return _decideCancelled(entry, s, remote, onServer: onServer);
  }
  if (entry.meta.target == null) {
    return null; // Empfänger noch nicht gewählt.
  }
  if (state == null) {
    return PrepareOutbox(id);
  }
  final Manifest manifest = state.manifest;
  final Duration age = s.localNow.difference(manifest.createdAt);
  final bool lifetimeOver = age > itemLifetime(manifest);
  final int? askAbove = _askAboveFor(entry, s);

  if (!state.committed) {
    if (age > uploadWindow(manifest, fileWait: s.uploadWait)) {
      return FinishOutbox(id, HistoryOutcome.expired, deleteRemote: onServer);
    }
    // WHY direkt nur vor dem Upload: liegt das Element erst auf WebDAV, holt es sich jeder
    // Empfänger dort; ein zweiter Weg brächte nur doppelte Übertragung.
    final SendDirect? direct = _directStep(state, s, askAbove: askAbove);
    if (direct != null) {
      return direct;
    }
    final RetryDirect? retry = _retryStep(state, s, askAbove: askAbove);
    if (retry != null) {
      return retry;
    }
    if (remote == null || !_viaServer(entry)) {
      return null;
    }
    if (!fitsWebdav(manifest, s.webdavMax)) {
      return null; // Wartet auf einen direkten Weg (PLAN D8).
    }
    return overSizeLimit(manifest, askAbove: askAbove, via: null) ? null : UploadItem(id);
  }
  if (remote == null) {
    return null;
  }
  if (!onServer) {
    // Andere Geräte haben aufgeräumt, bevor dieses alle Bestätigungen gesehen hat.
    return FinishOutbox(
      id,
      lifetimeOver ? HistoryOutcome.expired : HistoryOutcome.removed,
      deleteRemote: false,
    );
  }
  final RemoteItem? detail = s.details[id];
  if (detail == null || !s.freshDetails.contains(id)) {
    // WHY jeder Lauf: nur so erfährt der Sender zeitnah von Bestätigungen.
    return FetchItemDetail(id);
  }
  if (detail.status != ManifestStatus.valid) {
    return FinishOutbox(id, HistoryOutcome.removed, deleteRemote: true);
  }
  final VerifyAcks? verify = _verifyStep(state, detail, s);
  if (verify != null) {
    return verify;
  }
  final DateTime? committedAt = detail.manifestModified;
  if (committedAt != null && s.serverNow.difference(committedAt) > itemLifetime(manifest)) {
    return FinishOutbox(id, HistoryOutcome.expired, deleteRemote: true);
  }
  return null;
}

/// Bestätigungen (oder Absagen) auf dem Server, die dieser Sender noch nicht geprüft hat.
VerifyAcks? _verifyStep(OutboxState state, RemoteItem detail, SyncSnapshot s) {
  final String id = state.manifest.itemId;
  final List<String> unverified = state.manifest.recipients
      .where(
        (String r) =>
            detail.acks.containsKey(r) && !state.isDone(r) && !s.rejectedAcks.contains('$id/$r'),
      )
      .toList();
  return unverified.isEmpty ? null : VerifyAcks(id, unverified);
}

/// Eigenes Element, bei dem der Nutzer „X" getippt hat (PROTOCOL §5/§6 „Abbrechen").
SyncAction? _decideCancelled(
  OutboxEntry entry,
  SyncSnapshot s,
  Map<String, DateTime?>? remote, {
  required bool onServer,
}) {
  final String id = entry.meta.id;
  final OutboxState? state = entry.state;
  if (state == null) {
    return FinishOutbox(id, HistoryOutcome.cancelled, deleteRemote: onServer);
  }
  final NotifyCancel? notice = _cancelNotice(state, s);
  if (notice != null) {
    return notice;
  }
  if (remote == null) {
    // WHY warten: liegt es (vielleicht) fertig auf dem Server, lüden Empfänger es sonst noch.
    // `committed` allein genügt nicht – die Antwort auf das MOVE kann verloren gegangen sein.
    final bool mayBeOnServer =
        _viaServer(entry) && (state.committed || fitsWebdav(state.manifest, s.webdavMax));
    return mayBeOnServer ? null : FinishOutbox(id, HistoryOutcome.cancelled, deleteRemote: false);
  }
  if (onServer && state.committed) {
    // WHY erst Bestätigungen prüfen: kam es schon an, stimmt „angekommen", nicht „abgebrochen".
    final RemoteItem? detail = s.details[id];
    if (detail == null || !s.freshDetails.contains(id)) {
      return FetchItemDetail(id);
    }
    final VerifyAcks? verify = detail.status == ManifestStatus.valid
        ? _verifyStep(state, detail, s)
        : null;
    if (verify != null) {
      return verify;
    }
  }
  // WHY wie bei `allDone`: hat es einer bekommen, ist es (dort) angekommen.
  final HistoryOutcome outcome = state.delivered.isEmpty
      ? HistoryOutcome.cancelled
      : HistoryOutcome.delivered;
  return FinishOutbox(id, outcome, deleteRemote: onServer);
}

/// Nächster offener Empfänger mit direktem Weg, dem der Abbruch noch nicht gemeldet wurde.
/// WHY auch ohne laufende Übertragung: ein früher abgerissener Direktversand hinterließ dort
/// vielleicht einen Teil, der sonst 24 h als „pausiert" stehen bliebe.
NotifyCancel? _cancelNotice(OutboxState state, SyncSnapshot s) {
  final Manifest manifest = state.manifest;
  for (final String recipient in manifest.recipients) {
    if (state.isDone(recipient) ||
        s.cancelNotified.contains((itemId: manifest.itemId, deviceId: recipient))) {
      continue;
    }
    // Größengrenze egal: die Meldung ist klein.
    final DirectRoute? route = chooseRoute(manifest, recipient, s, askAbove: null);
    if (route != null) {
      return NotifyCancel(manifest.itemId, recipient, route);
    }
  }
  return null;
}

bool _needsFetch(String id, SyncSnapshot s, Map<String, DateTime?> remote) {
  final RemoteItem? detail = s.details[id];
  if (detail == null) {
    return true;
  }
  if (s.freshDetails.contains(id)) {
    return false;
  }
  final bool senderNowTrusted =
      detail.status == ManifestStatus.unknownSender && s.trustedIds.contains(detail.claimedSender);
  // WHY: der Ordner-Zeitstempel hat Sekundenauflösung (und ändert sich nicht auf jedem Server,
  // wenn eine Datei dazukommt).  Ein Manifest, das kurz nach dem letzten Blick erscheint,
  // bliebe sonst bis zum Prüfintervall unbemerkt – länger, als die Zwischenablage lebt.
  final DateTime? lastActivity = detail.lastActivity;
  final bool uploadInProgress =
      detail.status == ManifestStatus.missing &&
      lastActivity != null &&
      s.serverNow.difference(lastActivity) < config.incompleteFastRecheck;
  return remote[id] != detail.folderModified ||
      s.serverNow.difference(detail.fetchedAt) >= config.remoteRecheckInterval ||
      senderNowTrusted ||
      uploadInProgress;
}

/// Ein Element auf dem Server, das nicht aus der eigenen Outbox stammt.
SyncAction? _decideRemote(
  String id,
  InboxEntry? inbox,
  SyncSnapshot s,
  Map<String, DateTime?> remote,
) {
  if (_needsFetch(id, s, remote)) {
    return FetchItemDetail(id);
  }
  final RemoteItem detail = s.details[id]!;
  final CleanupVerdict verdict = cleanupVerdict(detail, serverNow: s.serverNow, selfId: s.selfId);
  if (verdict == CleanupVerdict.deleteFolder) {
    // Abgelaufenes wird nie mehr geladen (PLAN D29: Empfänger ignorieren ältere Elemente).
    return DeleteRemoteItem(id);
  }
  final Manifest? manifest = detail.manifest;
  // WHY Absender erneut prüfen: der Stand kann aus der Zeit vor einem „Sperren" stammen.
  if (manifest != null &&
      manifest.recipients.contains(s.selfId) &&
      s.trustedIds.contains(manifest.sender)) {
    final SyncAction? incoming = _decideIncoming(manifest, inbox, s, detail);
    if (incoming != null) {
      return incoming;
    }
  }
  return verdict == CleanupVerdict.deleteChunks ? DeleteRemoteChunks(id) : null;
}

/// Was mit einem Eingang geschehen darf.
enum IncomingVerdict {
  /// Nichts: schon verworfen, zu alt (Replay-Schutz) oder wartet auf den Nutzer.
  ignore,

  /// Nur anbieten (PLAN D11).
  offer,

  /// Laden (WebDAV) bzw. annehmen (Direktweg).
  load,

  /// Schon vollständig empfangen.
  done,
}

/// Die Empfangsregel (PLAN D9, D11, D12) – dieselbe für WebDAV-Abruf und Direktempfang.
/// [via] = Weg, auf dem die Daten kämen; `null` = WebDAV.
IncomingVerdict incomingVerdict(
  Manifest manifest, {
  required InboxEntry? inbox,
  required bool seen,
  required bool received,
  required DateTime localNow,
  required bool foreground,
  required int? askAbove,
  required AddressKind? via,
}) {
  // Automatisch: gezielt an dieses Gerät, Zwischenablage (D12) oder App im Vordergrund.
  final bool automatic = manifest.isTargeted || manifest.clipboard || foreground;
  bool mayLoad({required bool userRequested}) =>
      userRequested || (automatic && !overSizeLimit(manifest, askAbove: askAbove, via: via));

  switch (inbox?.status) {
    case null:
      if (received) {
        return IncomingVerdict.done;
      }
      if (seen || _outsideSignedLifetime(manifest, localNow)) {
        return IncomingVerdict.ignore;
      }
      return mayLoad(userRequested: false) ? IncomingVerdict.load : IncomingVerdict.offer;
    case InboxStatus.offered || InboxStatus.downloading:
      return mayLoad(userRequested: inbox!.userRequested)
          ? IncomingVerdict.load
          : IncomingVerdict.ignore;
    case InboxStatus.received || InboxStatus.acked:
      return IncomingVerdict.done;
    case InboxStatus.declined:
      return IncomingVerdict.ignore;
  }
}

/// Ein gültiges Element auf dem Server, das an dieses Gerät gerichtet ist.
SyncAction? _decideIncoming(
  Manifest manifest,
  InboxEntry? inbox,
  SyncSnapshot s,
  RemoteItem detail,
) {
  final String id = manifest.itemId;
  if (inbox?.status == InboxStatus.declined) {
    // Absage liegt noch nicht auf dem Server → hinlegen, damit der Sender aufhört.
    return detail.acks.containsKey(s.selfId) ? null : WriteDecline(id);
  }
  final IncomingVerdict verdict = incomingVerdict(
    manifest,
    inbox: inbox,
    seen: s.seen.contains(id),
    received: s.received.containsKey(id),
    localNow: s.localNow,
    foreground: s.foreground,
    askAbove: s.askAbove,
    via: null,
  );
  switch (verdict) {
    case IncomingVerdict.ignore:
      return null;
    case IncomingVerdict.offer:
      return OfferIncoming(id);
    case IncomingVerdict.load:
      return DownloadItem(id);
    case IncomingVerdict.done:
      if (inbox?.status == InboxStatus.received) {
        return WriteAck(id, remotePresent: true);
      }
      // Direkt empfangen und bestätigt, aber die Bestätigung liegt nicht auf dem Server.
      final DateTime? receivedAt = inbox?.receivedAt ?? s.received[id];
      return receivedAt == null || detail.acks.containsKey(s.selfId)
          ? null
          : ConfirmReceived(id, receivedAt);
  }
}

/// Zweite Schranke neben der Serveruhr: das vom Absender unterschriebene `createdAt`.
/// WHY: den Datei-Zeitstempel setzt der Server; ohne diese Prüfung könnte er ein altes
/// Element erneut einspielen, sobald es aus der „gesehen"-Liste gefallen ist.
bool _outsideSignedLifetime(Manifest manifest, DateTime localNow) {
  final Duration age = localNow.difference(manifest.createdAt);
  return age > signedLifetime(manifest) + config.clockSkewTolerance ||
      age < -config.clockSkewTolerance;
}

/// Ein Eingang, dessen Element nicht (mehr) auf dem Server liegt.
/// Unfertiges Element einer entfernten Freundschaft → sofort verwerfen (der Freund kann es nicht
/// mehr beenden).
SyncAction? _decideVanished(InboxEntry entry, DateTime localNow, Set<String> friendships) =>
    switch (entry.status) {
      InboxStatus.offered || InboxStatus.downloading
          when entry.friendId != null && !friendships.contains(entry.friendId) =>
        DropIncoming(entry.itemId, HistoryOutcome.removed),
      // WHY Ausnahme: direkt begonnene Elemente lagen nie auf dem Server; sie warten auf
      // Fortsetzen oder Wegwechsel, aber nicht ewig.
      InboxStatus.offered || InboxStatus.downloading =>
        entry.directAt != null &&
                localNow.difference(entry.directAt!) < config.directPartialRetention
            ? null
            : DropIncoming(entry.itemId, vanishedOutcome(entry, localNow)),
      InboxStatus.received => WriteAck(entry.itemId, remotePresent: false),
      InboxStatus.acked => null,
      // WHY bis Fristende: solange könnte der Sender es noch direkt schicken → dann absagen.
      InboxStatus.declined =>
        _outsideSignedLifetime(entry.manifest, localNow) ? ForgetDeclined(entry.itemId) : null,
    };

/// Warum ein unfertiger Eingang verschwand.  Vor Fristende löscht nur der Absender den Ordner
/// (Abbrechen, PROTOCOL §5).  WHY ab `createdAt` gerechnet: die Frist auf dem Server beginnt
/// erst beim Commit, also später – „Frist" wird so nie zu früh vermutet (bis auf Uhrabweichung).
/// Ein direkt begonnener Eingang lag evtl. nie auf dem Server: ob der Absender abbrach oder bloß
/// nicht mehr kam, ist dann unbekannt → „Frist".
HistoryOutcome vanishedOutcome(InboxEntry entry, DateTime localNow) {
  // WHY Abstand zum Fristende: geht die eigene Uhr nach, sähe ein normal abgelaufenes Element
  // sonst wie abgebrochen aus.
  final bool nearLifetimeEnd =
      localNow.difference(entry.manifest.createdAt) >
      itemLifetime(entry.manifest) - config.vanishedNearEnd;
  return nearLifetimeEnd || entry.directAt != null
      ? HistoryOutcome.expired
      : HistoryOutcome.cancelledByPeer;
}
