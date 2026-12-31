// WHAT: Was die Liste „Aktivität" unter den Senden-Knöpfen zeigt: je Element Phase, Fortschritt, Weg; mehrere Dateien eines Stapels als ein Eintrag (PLAN D30).
// WHY: rein und ohne Widgets: Entscheidung (was wird angezeigt) testbar, die Oberfläche zeichnet nur.

import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/progress.dart';

enum ActivityPhase {
  /// Ausgang: Empfänger stehen fest, Prüfsumme wird gerechnet.
  preparing,

  /// Ausgang: vorbereitet, gerade läuft keine Übertragung.
  queued,

  /// Ausgang: wartet nur wegen der Größengrenze auf „trotzdem senden" (PLAN D9).
  held,

  /// Ausgang: zu groß für WebDAV, wartet auf WLAN oder Tailscale (PLAN D8).
  directOnly,

  /// Ausgang: Übertragung läuft.
  sending,

  /// Ausgang: liegt auf dem Server, mindestens ein Empfänger hat noch nicht abgeholt.
  waitingForPickup,

  /// Ausgang: alle haben bestätigt; wird gleich abgeschlossen.
  delivered,

  /// Ausgang: „X" getippt; wartet, bis Server bzw. Empfänger Bescheid wissen (PLAN D37).
  cancelling,

  /// Eingang: wartet auf „Herunterladen" (PLAN D11).
  offered,

  /// Eingang: Übertragung läuft.
  receiving,

  /// Eingang: teilweise geladen, gerade läuft nichts (Abbruch, wird fortgesetzt).
  paused,

  /// Eingang: vollständig; wird gespeichert, kopiert oder wartet auf den Speicherort.
  finishing,
}

/// Ein Element in der Liste.
class ActivityItem {
  const ActivityItem({
    required this.itemId,
    required this.batchId,
    required this.direction,
    required this.kind,
    required this.clipboard,
    required this.name,
    required this.peers,
    required this.arrived,
    required this.phase,
    required this.fraction,
    required this.rate,
    required this.way,
    required this.inbox,
    required this.heldWay,
    required this.large,
    required this.size,
  });

  final String itemId;
  final String? batchId;
  final TransferDirection direction;
  final ItemKind kind;
  final bool clipboard;
  final String name;

  /// Gesendet: Empfänger (leer, solange nicht vorbereitet).  Empfangen: Absender.
  final List<String> peers;

  /// Ausgang: Empfänger mit Bestätigung.
  final Set<String> arrived;
  final ActivityPhase phase;

  /// 0…1 für einen Balken; `null` = kein Balken.
  final double? fraction;

  /// Aktuelle Geschwindigkeit (Bytes/s) der laufenden Übertragung; `null` = keine oder zu kurz.
  final double? rate;

  /// Weg der laufenden (oder bei WebDAV: erfolgten) Übertragung; `null` = noch keiner.
  final TransferWay? way;

  /// Eingang dahinter (für „Herunterladen", „Kopieren", Speicherort).
  final InboxEntry? inbox;

  /// Freundschaft des Absenders (nur Empfang von einem Freund).
  String? get friendId => inbox?.friendId;

  /// Phase `held`: über welchen Weg „trotzdem senden" ginge.
  final HeldWay? heldWay;

  /// Eingang angeboten und über der Größengrenze ohne WLAN (PLAN D9) → Größe zeigen.
  final bool large;

  /// Bytes; `null` vor dem Vorbereiten (Ausgang).
  final int? size;

  /// „X" möglich: Ausgang bis zum Abschluss, Eingang bis er vollständig ist.
  /// WHY nicht danach: ein vollständig empfangenes Element ist schon bestätigt.
  bool get cancellable => switch (phase) {
    ActivityPhase.delivered || ActivityPhase.finishing || ActivityPhase.cancelling => false,
    _ => true,
  };

  /// Für den Stapel: wie weit dieses Element ist (fertige zählen voll).
  double get share => switch (phase) {
    ActivityPhase.waitingForPickup || ActivityPhase.delivered || ActivityPhase.finishing => 1,
    _ => fraction ?? 0,
  };
}

sealed class ActivityRow {
  const ActivityRow();
}

final class SingleRow extends ActivityRow {
  const SingleRow(this.item);

  final ActivityItem item;
}

/// Mehrere Dateien, die zusammen geteilt wurden.
final class BatchRow extends ActivityRow {
  const BatchRow(this.batchId, this.items);

  final String batchId;
  final List<ActivityItem> items;

  TransferDirection get direction => items.first.direction;

  /// Mittel über die Elemente.  WHY nicht nach Bytes: vor dem Vorbereiten ist die Größe unbekannt.
  double get fraction =>
      items.map((ActivityItem i) => i.share).reduce((a, b) => a + b) / items.length;

  /// Summe der aktuellen Geschwindigkeiten; `null` = keine gemessen.
  double? get rate {
    final List<double> rates = items.map((ActivityItem i) => i.rate).nonNulls.toList();
    return rates.isEmpty ? null : rates.reduce((double a, double b) => a + b);
  }

  /// Läuft gerade eine Übertragung, ihr Weg.
  TransferWay? get way => items
      .where(
        (ActivityItem i) => i.phase == ActivityPhase.sending || i.phase == ActivityPhase.receiving,
      )
      .map((ActivityItem i) => i.way)
      .firstOrNull;
}

ActivityItem outboxItem(
  OutboxEntry entry,
  Map<String, LiveTransfer> live,
  HeldWay? held,
  int webdavMax,
) {
  final OutboxMeta meta = entry.meta;
  final OutboxState? state = entry.state;
  final LiveTransfer? running = live[meta.id];
  final ActivityPhase phase = switch (state) {
    _ when meta.cancelled => ActivityPhase.cancelling,
    null => ActivityPhase.preparing,
    _ when running != null => ActivityPhase.sending,
    _ when held != null => ActivityPhase.held,
    final OutboxState s when waitsForDirect(s, webdavMax) => ActivityPhase.directOnly,
    final OutboxState s when s.allDone => ActivityPhase.delivered,
    final OutboxState s when s.committed => ActivityPhase.waitingForPickup,
    _ => ActivityPhase.queued,
  };
  return ActivityItem(
    itemId: meta.id,
    batchId: meta.batchId,
    direction: TransferDirection.send,
    kind: meta.kind,
    clipboard: meta.clipboard,
    name: meta.name,
    peers: state?.manifest.recipients ?? const <String>[],
    arrived: state?.delivered.keys.toSet() ?? const <String>{},
    phase: phase,
    fraction: switch (phase) {
      ActivityPhase.sending => running?.fraction,
      _ => null,
    },
    rate: switch (phase) {
      ActivityPhase.sending => running?.bytesPerSecond,
      _ => null,
    },
    way: switch (phase) {
      ActivityPhase.sending => running?.way,
      ActivityPhase.waitingForPickup => TransferWay.webdav,
      _ => null,
    },
    inbox: null,
    heldWay: phase == ActivityPhase.cancelling ? null : held,
    large: false,
    size: state?.manifest.size,
  );
}

ActivityItem inboxItem(InboxEntry entry, Map<String, LiveTransfer> live, int? askAbove) {
  final Manifest m = entry.manifest;
  final LiveTransfer? running = live[m.itemId];
  final ActivityPhase phase = switch (entry.status) {
    InboxStatus.offered => ActivityPhase.offered,
    InboxStatus.downloading when running != null => ActivityPhase.receiving,
    InboxStatus.downloading => ActivityPhase.paused,
    InboxStatus.received || InboxStatus.acked => ActivityPhase.finishing,
    InboxStatus.declined => throw ArgumentError(
      'Abgesagter Eingang ${m.itemId} ist keine Aktivität',
    ),
  };
  final int doneBytes = entry.doneChunks
      .map((int i) => sealedChunkLength(m, i))
      .fold(0, (int a, int b) => a + b);
  final int total = sealedTotal(m);
  return ActivityItem(
    itemId: m.itemId,
    batchId: m.batchId,
    direction: TransferDirection.receive,
    kind: m.kind,
    clipboard: m.clipboard,
    name: m.name,
    peers: <String>[m.sender],
    arrived: const <String>{},
    phase: phase,
    fraction: switch (phase) {
      ActivityPhase.receiving => running?.fraction,
      ActivityPhase.paused => total <= 0 ? 0 : doneBytes / total,
      _ => null,
    },
    rate: switch (phase) {
      ActivityPhase.receiving => running?.bytesPerSecond,
      _ => null,
    },
    way: running?.way,
    inbox: entry,
    heldWay: null,
    large: phase == ActivityPhase.offered && overSizeLimit(m, askAbove: askAbove, via: null),
    size: m.size,
  );
}

/// Eingang zuerst (wartet evtl. auf einen Tipp), dann Ausgang; Stapel an der Stelle ihres ersten
/// Elements.  Ein Stapel mit nur noch einem Element ist ein normaler Eintrag.
/// [held] = Elemente, die auf „trotzdem senden" warten; [askAbove] = Größengrenze (PLAN D9);
/// [webdavMax] = größere eigene Elemente warten auf einen direkten Weg (PLAN D8).
List<ActivityRow> activityRows({
  required List<InboxEntry> inbox,
  required List<OutboxEntry> outbox,
  required Map<String, LiveTransfer> live,
  required Map<String, HeldWay> held,
  required int? askAbove,
  required int webdavMax,
}) {
  // WHY abgesagte Eingänge ausblenden: sie stehen schon im Verlauf.  Abgebrochene Ausgänge
  // bleiben als „wird abgebrochen" sichtbar: in den Verlauf kommen sie erst nach dem Aufräumen.
  final List<ActivityItem> items = <ActivityItem>[
    ...inbox
        .where((InboxEntry e) => e.status != InboxStatus.declined)
        .map((InboxEntry e) => inboxItem(e, live, askAbove)),
    ...outbox.map((OutboxEntry e) => outboxItem(e, live, held[e.meta.id], webdavMax)),
  ];
  String? groupOf(ActivityItem i) => switch (i.batchId) {
    null => null,
    final String b => '${i.direction.name}/$b',
  };
  final Map<String, List<ActivityItem>> batches = <String, List<ActivityItem>>{};
  for (final ActivityItem i in items) {
    if (groupOf(i) case final String key) {
      batches.putIfAbsent(key, () => <ActivityItem>[]).add(i);
    }
  }
  final Set<String> placed = <String>{};
  return <ActivityRow>[
    for (final ActivityItem i in items)
      if (groupOf(i) case final String key when batches[key]!.length > 1) ...<ActivityRow>[
        if (placed.add(key)) BatchRow(i.batchId!, batches[key]!),
      ] else
        SingleRow(i),
  ];
}
