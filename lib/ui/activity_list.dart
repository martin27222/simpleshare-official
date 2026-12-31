// WHAT: Liste unter den Senden-Knöpfen: laufende und wartende Übertragungen, Link für andere, Verlauf – alles im selben Aussehen (Titel, Status, Balken, Details).
// WHY: eine Liste: vorher standen Status an drei Stellen in drei Formen (Hinweis unten, Ausgang, Banner).

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/activity.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/delivery.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/progress.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/place_sheet.dart';
import 'package:simpleshare/ui/theme.dart';

/// Ein Eintrag: Symbol, Titel, Statuszeile, darunter optional Balken und Detailzeile.
class TransferTile extends StatelessWidget {
  const TransferTile({
    required this.icon,
    required this.title,
    required this.status,
    this.bar = const NoBar(),
    this.details,
    this.trailing,
    super.key,
  });

  final IconData icon;
  final String title;
  final String status;
  final BarState bar;
  final String? details;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(status),
          ...switch (bar) {
            NoBar() => const <Widget>[],
            Bar(:final double? value) => <Widget>[
              const SizedBox(height: Gap.xs),
              LinearProgressIndicator(value: value),
            ],
          },
          if (details case final String d) Text(d, style: text.bodySmall),
        ],
      ),
      trailing: trailing,
    );
  }
}

sealed class BarState {
  const BarState();
}

final class NoBar extends BarState {
  const NoBar();
}

/// [value] `null` = läuft, Umfang unbekannt.
final class Bar extends BarState {
  const Bar(this.value);

  final double? value;
}

int _percent(double fraction) => (100 * fraction).floor();

/// Gerätename zu einer ID.
/// Name des Geräts [deviceId] in der Freundschaft [friendId] (`null` = eigene Gruppe oder
/// Empfänger), wie `AppView.nameOf`.
typedef NameOf = String Function(String deviceId, String? friendId);

/// Laufendes und Wartendes (ohne Verlauf).
class ActivityRows extends StatelessWidget {
  const ActivityRows({required this.controller, required this.view, super.key});

  final AppController controller;
  final AppView view;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final AppSettings settings = controller.node.settings;
    String nameOf(String id, String? friendId) => view.nameOf(id, friendId) ?? s.unknownDevice;
    final List<ActivityRow> rows = activityRows(
      inbox: view.inbox,
      outbox: view.outbox,
      live: controller.transfers,
      held: controller.node.held,
      askAbove: controller.node.askAbove,
      webdavMax: controller.node.settings.webdavMaxBytes,
    );
    return Column(
      children: <Widget>[
        if (controller.linkJob case final LinkJob job) LinkJobTile(job: job),
        for (final ActivityRow row in rows)
          switch (row) {
            SingleRow(:final ActivityItem item) => _ItemTile(
              controller: controller,
              item: item,
              nameOf: nameOf,
              details: settings.showTransferDetails,
            ),
            BatchRow() => _BatchTile(
              controller: controller,
              row: row,
              nameOf: nameOf,
              details: settings.showTransferDetails,
            ),
          },
      ],
    );
  }
}

String _title(Strings s, ActivityItem item) =>
    item.clipboard ? s.kind(item.kind, clipboard: true) : item.name;

String _peers(Strings s, TransferDirection direction, List<String> names) => switch (direction) {
  TransferDirection.send => s.to(names.join(', ')),
  TransferDirection.receive => s.from(names.join(', ')),
};

/// Teile einer Statuszeile; leere fallen weg.
/// Anteil von [part] an [whole], ganze Prozent.
String _share(Duration part, Duration whole) => whole.inMicroseconds <= 0
    ? '–'
    : '${(part.inMicroseconds * 100 / whole.inMicroseconds).round()} %';

String _line(List<String> parts) => parts.where((String p) => p.isNotEmpty).join(' · ');

class _ItemTile extends StatelessWidget {
  const _ItemTile({
    required this.controller,
    required this.item,
    required this.nameOf,
    required this.details,
  });

  final AppController controller;
  final ActivityItem item;
  final NameOf nameOf;
  final bool details;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final InboxEntry? inbox = item.inbox;
    // WHY vor allem anderen: vom Freund wird erst nach „Annehmen“ gespeichert (Plan F_freunde E10).
    final bool asks =
        inbox != null &&
        inbox.status == InboxStatus.acked &&
        (controller.view?.awaitingAcceptance.contains(inbox.itemId) ?? false);
    final Delivery? waiting = inbox != null && inbox.status == InboxStatus.acked && !asks
        ? deliveryFor(
            inbox.manifest,
            controller.node.settings,
            // WHY nur Anzeige: ob ein Text „Kopieren“ anbietet, entscheidet der Absender.
            autoCopy:
                inbox.friendId == null &&
                (controller.view?.trust.devices.containsKey(inbox.manifest.sender) ?? false),
          )
        : null;
    final List<String> pending = item.peers
        .where((String id) => !item.arrived.contains(id))
        .map((String id) => nameOf(id, item.friendId))
        .toList();
    final String status = switch (item.phase) {
      ActivityPhase.preparing => s.preparing,
      ActivityPhase.queued => s.waitingToSend,
      ActivityPhase.held => s.largeWaiting(item.size!),
      ActivityPhase.directOnly => s.directOnly,
      ActivityPhase.sending => s.sendingPct(_percent(item.fraction ?? 0)),
      ActivityPhase.waitingForPickup => s.waitingForPickup(pending.join(', ')),
      ActivityPhase.delivered => s.arrived,
      ActivityPhase.cancelling => s.cancelling,
      // WHY Größe: ohne WLAN zeigt das Angebot, was „Herunterladen" kostet (PLAN D9).
      ActivityPhase.offered when item.large => '${s.largeVia(item.size!)} · ${s.download}',
      ActivityPhase.offered => s.download,
      ActivityPhase.receiving => s.receivingPct(_percent(item.fraction ?? 0)),
      ActivityPhase.paused => s.pausedPct(_percent(item.fraction ?? 0)),
      ActivityPhase.finishing when asks => s.waitsForAccept,
      ActivityPhase.finishing => switch (waiting) {
        OfferCopy() => s.copy,
        AskPlace() => s.choosePlace,
        _ => s.saving,
      },
    };
    return TransferTile(
      icon: item.direction == TransferDirection.send ? Icons.upload : Icons.download,
      title: _title(s, item),
      status: _line(<String>[
        if (item.peers.isNotEmpty)
          _peers(
            s,
            item.direction,
            item.peers.map((String id) => nameOf(id, item.friendId)).toList(),
          ),
        status,
        if (item.rate case final double rate) s.rate(rate),
        if ((details, item.way) case (true, final TransferWay way)) s.way(way),
      ]),
      bar: switch (item.phase) {
        ActivityPhase.preparing => const Bar(null),
        ActivityPhase.sending ||
        ActivityPhase.receiving ||
        ActivityPhase.paused => Bar(item.fraction),
        _ => const NoBar(),
      },
      trailing: _withCancel(
        context,
        controller,
        <ActivityItem>[item],
        switch ((inbox, waiting)) {
          (final InboxEntry e, _) when asks => Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextButton(
                onPressed: () => runShown(context, () => controller.node.declineItem(e.itemId)),
                child: Text(s.declineItem),
              ),
              TextButton(
                onPressed: () => runShown(context, () => controller.node.acceptItem(e.itemId)),
                child: Text(s.acceptItem),
              ),
            ],
          ),
          _ when item.heldWay != null => TextButton(
            onPressed: () => runShown(context, () => controller.node.sendLarge(item.itemId)),
            child: Text(s.sendVia(item.heldWay!)),
          ),
          (final InboxEntry e, _) when e.status == InboxStatus.offered => TextButton(
            onPressed: () => runShown(context, () => controller.node.download(e.itemId)),
            child: Text(s.download),
          ),
          (final InboxEntry e, AskPlace()) => TextButton(
            onPressed: () => openPlaceSheet(context, controller, e.itemId),
            child: Text(s.choosePlace),
          ),
          (final InboxEntry e, OfferCopy()) => TextButton(
            onPressed: () => runShown(context, () => controller.node.copyNow(e.itemId)),
            child: Text(s.copy),
          ),
          _ => null,
        },
      ),
    );
  }
}

/// Knopf der Zeile, rechts daneben „X" (PROTOCOL §5 „Abbrechen"), solange etwas abzubrechen ist.
/// WHY ohne Rückfrage: ein Abbruch kostet nur erneutes Senden; eine Rückfrage kostet jedes Mal.
Widget? _withCancel(
  BuildContext context,
  AppController controller,
  List<ActivityItem> items,
  Widget? action,
) {
  final bool cancellable = items.any((ActivityItem i) => i.cancellable);
  if (!cancellable) {
    return action;
  }
  final Widget cancel = IconButton(
    icon: const Icon(Icons.close),
    tooltip: stringsOf(context).cancelTransfer,
    onPressed: () => runShown(context, () => controller.node.cancel(items)),
  );
  return action == null
      ? cancel
      : Row(mainAxisSize: MainAxisSize.min, children: <Widget>[action, cancel]);
}

/// Mehrere Dateien eines Stapels: ein Eintrag, aufklappbar zu den einzelnen Dateien.
class _BatchTile extends StatelessWidget {
  const _BatchTile({
    required this.controller,
    required this.row,
    required this.nameOf,
    required this.details,
  });

  final AppController controller;
  final BatchRow row;
  final NameOf nameOf;
  final bool details;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final List<String> peers = row.items
        .expand((ActivityItem i) => i.peers.map((String id) => nameOf(id, i.friendId)))
        .toSet()
        .toList();
    final int percent = _percent(row.fraction);
    final TransferWay? way = row.way;
    return ExpansionTile(
      key: PageStorageKey<String>('batch-${row.batchId}'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(left: Gap.l),
      leading: Icon(row.direction == TransferDirection.send ? Icons.upload : Icons.download),
      // WHY eigenes Symbol zum Aufklappen: ein eigenes `trailing` ersetzt das von ExpansionTile.
      trailing: _withCancel(context, controller, row.items, const Icon(Icons.expand_more)),
      title: Text(s.batchTitle(row.items.length)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _line(<String>[
              if (peers.isNotEmpty) _peers(s, row.direction, peers),
              switch (row.direction) {
                TransferDirection.send => s.sendingPct(percent),
                TransferDirection.receive => s.receivingPct(percent),
              },
              if (row.rate case final double rate) s.rate(rate),
              if (details && way != null) s.way(way),
            ]),
          ),
          const SizedBox(height: Gap.xs),
          LinearProgressIndicator(value: row.fraction),
        ],
      ),
      children: <Widget>[
        for (final ActivityItem item in row.items)
          _ItemTile(controller: controller, item: item, nameOf: nameOf, details: details),
      ],
    );
  }
}

/// „Link für andere" wird gepackt oder hochgeladen.
class LinkJobTile extends StatelessWidget {
  const LinkJobTile({required this.job, super.key});

  final LinkJob job;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final String? name = job.name;
    final bool counting = name != null && job.total > 0;
    return TransferTile(
      icon: Icons.link,
      title: name ?? s.shareAsLink,
      status: counting ? s.linkUploading(name, job.done, job.total) : s.linkPacking,
      bar: Bar(counting ? job.done / job.total : null),
    );
  }
}

/// Ein Eintrag des Verlaufs, im selben Aussehen wie die laufenden.
class HistoryTile extends StatelessWidget {
  const HistoryTile({
    required this.entry,
    required this.nameOf,
    required this.details,
    required this.stages,
    super.key,
  });

  final HistoryEntry entry;
  final NameOf nameOf;
  final bool details;

  /// Zeitaufteilung je Übertragung als eigene Zeile(n).
  final bool stages;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final bool sent = entry.direction == HistoryDirection.sent;
    String peerName(String id) => nameOf(id, entry.friendId);
    final List<String> names = entry.peers.map(peerName).toList();
    String record(TransferRecord r) =>
        _line(<String>[s.way(r.way), s.duration(r.duration), s.speed(entry.size, r.duration)]);
    // WHY Anteil nur ohne Vorbereiten: es liegt vor der Dauer der Übertragung.
    String breakdown(TransferRecord r) => _line(
      stageBreakdown(r)
          .map(
            ((TransferStage?, Duration) e) => switch (e) {
              (TransferStage.prepare, final Duration d) =>
                '${s.stage(TransferStage.prepare)} ${s.duration(d)}',
              (final TransferStage? stage, final Duration d) =>
                '${s.stage(stage)} ${s.duration(d)} (${_share(d, r.duration)})',
            },
          )
          .toList(),
    );
    final Map<String, TransferRecord> transfers = entry.transfers;
    // WHY Namen nur bei mehreren: bei einer Gegenstelle steht sie schon in der Statuszeile.
    String named(String deviceId, String text) =>
        transfers.length > 1 ? '${peerName(deviceId)}: $text' : text;
    final List<String> lines = <String>[
      if (details && transfers.isNotEmpty)
        transfers.entries
            .map((MapEntry<String, TransferRecord> e) => named(e.key, record(e.value)))
            .join(', '),
      if (stages)
        for (final MapEntry<String, TransferRecord> e in transfers.entries)
          if (breakdown(e.value) case final String b when b.isNotEmpty) named(e.key, b),
      // WHY mit der Zeitaufteilung: beides dient der Fehlersuche, nicht dem Alltag.
      if (stages)
        for (final WayFailure f in entry.wayFailures)
          '${entry.peers.length > 1 ? '${peerName(f.deviceId)}: ' : ''}'
              '${s.way(f.way)}: ${s.directFault(f.fault)}',
    ];
    return TransferTile(
      icon: sent ? Icons.north_east : Icons.south_west,
      title: entry.name ?? s.kind(entry.kind, clipboard: entry.clipboard),
      status: _line(<String>[
        if (names.isNotEmpty)
          _peers(s, sent ? TransferDirection.send : TransferDirection.receive, names),
        switch (entry.failure) {
          null => s.outcome(entry.outcome, sent: sent),
          final FailureReason reason =>
            '${s.outcome(entry.outcome, sent: sent)}: ${s.failure(reason)}',
        },
        formatTime(entry.at),
      ]),
      details: lines.isEmpty ? null : lines.join('\n'),
    );
  }
}
