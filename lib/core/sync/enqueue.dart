// WHAT: Elemente in die lokale Outbox legen – der einzige Weg, etwas zu senden (PLAN §4 „Regel").
// WHY: jede Quelle (Teilen-Ziel, Drop, Kachel, Tastenkürzel) nutzt denselben Eingang; entschieden und übertragen wird erst in der SyncEngine.

import 'dart:convert';
import 'dart:io';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

/// Text, der nur aus einer http(s)-Adresse besteht, gilt als Link (PLAN D28).
ItemKind classifyText(String text) {
  final String trimmed = text.trim();
  final Uri? uri = trimmed.contains(RegExp(r'\s')) ? null : Uri.tryParse(trimmed);
  final bool isLink =
      uri != null && uri.host.isNotEmpty && (uri.isScheme('http') || uri.isScheme('https'));
  return isLink ? ItemKind.link : ItemKind.text;
}

ItemKind kindForMime(String mime) => mime.startsWith('image/') ? ItemKind.image : ItemKind.file;

/// Datei oder Bild.  [target] `null` = Empfänger wird danach in der Liste gewählt (PLAN D6).
/// Mehrere Dateien eines Teilen-Vorgangs bekommen dieselbe [batchId] (PLAN D30).
/// Liefert die ID des Elements.
Future<String> enqueueFile(
  LocalStore store, {
  required Stream<List<int>> data,
  required String name,
  required String mime,
  SendTarget? target,
  String? batchId,
  bool clipboard = false,
  Clock clock = systemClock,
}) async {
  final OutboxMeta meta = _fileMeta(name, mime, target, batchId, clipboard, clock);
  await store.addOutbox(meta, data);
  return meta.id;
}

/// Wie [enqueueFile] ohne Empfänger, übernimmt aber [file] selbst (wird verschoben, nicht
/// kopiert).  Nur für Dateien der App selbst (ZIP, PLAN D43), nie für Dateien des Nutzers.
Future<String> enqueueOwnedFile(
  LocalStore store, {
  required File file,
  required String name,
  required String mime,
  required Clock clock,
}) async {
  final OutboxMeta meta = _fileMeta(name, mime, null, null, false, clock);
  await store.moveIntoOutbox(meta, file);
  return meta.id;
}

OutboxMeta _fileMeta(
  String name,
  String mime,
  SendTarget? target,
  String? batchId,
  bool clipboard,
  Clock clock,
) => OutboxMeta(
  id: randomId(),
  kind: kindForMime(mime),
  clipboard: clipboard,
  name: name,
  mime: mime,
  batchId: batchId,
  createdAt: clock(),
  target: target,
  largeApproved: false,
  cancelled: false,
);

/// Geteilter Text oder Link: gilt als Zwischenablage-Element und geht ohne Auswahl an alle
/// (PLAN D6, D28).  [target] nur setzen, wenn die Einstellung „Liste zeigen" aktiv ist.
Future<String> enqueueText(
  LocalStore store,
  String text, {
  SendTarget? target = const SendToAll(),
  Clock clock = systemClock,
}) async {
  final String id = randomId();
  await store.addOutbox(
    OutboxMeta(
      id: id,
      kind: classifyText(text),
      clipboard: true,
      name: '',
      mime: 'text/plain; charset=utf-8',
      batchId: null,
      createdAt: clock(),
      target: target,
      largeApproved: false,
      cancelled: false,
    ),
    Stream<List<int>>.value(utf8.encode(text)),
  );
  return id;
}

/// Empfänger nachträglich festlegen (Tipp in der Empfängerliste).
Future<void> chooseTarget(LocalStore store, String itemId, SendTarget target) async {
  final OutboxEntry? entry = await store.outboxEntry(itemId);
  if (entry == null) {
    throw StateError('Kein Outbox-Eintrag $itemId');
  }
  await store.saveOutboxMeta(entry.meta.withTarget(target));
}

/// „Trotzdem senden": großes Element darf ohne WLAN raus (PLAN D9).
Future<void> approveLarge(LocalStore store, String itemId) async {
  final OutboxEntry? entry = await store.outboxEntry(itemId);
  if (entry == null) {
    throw StateError('Kein Outbox-Eintrag $itemId');
  }
  await store.saveOutboxMeta(entry.meta.withLargeApproved());
}

/// „X" bei einem eigenen Element: merken, dass es abgebrochen ist (Abschluss in `decide`).
/// `false` = nichts zu tun (schon abgeschlossen oder schon abgebrochen).
Future<bool> cancel(LocalStore store, String itemId) async {
  final OutboxEntry? entry = await store.outboxEntry(itemId);
  if (entry == null || entry.meta.cancelled) {
    return false;
  }
  await store.saveOutboxMeta(entry.meta.withCancelled());
  return true;
}
