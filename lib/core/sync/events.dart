// WHAT: Meldungen des Sync an die Plattform-Schicht (Benachrichtigung, Speichern, Zwischenablage).
// WHY: Ereignisse statt Rückfragen: der Kern kennt weder UI noch Betriebssystem.

import 'dart:io';

import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/decide.dart';

sealed class SyncEvent {
  const SyncEvent();
}

/// Ein Element liegt bereit, wird aber nicht automatisch geladen (PLAN D11) → „Herunterladen" anbieten.
final class ItemOffered extends SyncEvent {
  const ItemOffered(this.entry);

  final InboxEntry entry;
}

/// Vollständig, geprüft und bestätigt.  Die Plattform speichert oder kopiert [data]
/// (PLAN D11/D12) und ruft danach `SyncEngine.consume`.
final class ItemReceived extends SyncEvent {
  const ItemReceived(this.entry, this.data);

  final InboxEntry entry;
  final File data;
}

/// Daten passten nicht zum Manifest (verändert oder beschädigt) → verworfen.
final class IncomingRejected extends SyncEvent {
  const IncomingRejected(this.manifest, this.reason);

  final Manifest manifest;
  final String reason;
}

/// Ein angebotenes oder halb geladenes Element ist vom Server verschwunden (abgelaufen).
final class IncomingDropped extends SyncEvent {
  const IncomingDropped(this.entry);

  final InboxEntry entry;
}

/// Ein gesendetes Element ist abgeschlossen („zugestellt", „abgelaufen" …).
final class OutboxFinished extends SyncEvent {
  const OutboxFinished(this.itemId, this.outcome);

  final String itemId;
  final HistoryOutcome outcome;
}

/// Ein neues Gerät wartet auf „zulassen?" (PLAN D3).
final class DevicePending extends SyncEvent {
  const DevicePending(this.record);

  final DeviceRecord record;
}

/// Ein eigenes großes Element wartet ohne WLAN auf „trotzdem senden" (PLAN D9).
/// [way] = Weg, über den es dann ginge.
final class OutboxHeld extends SyncEvent {
  const OutboxHeld(this.itemId, this.way);

  final String itemId;
  final HeldWay way;
}
