// WHAT: Vom System geteilte Inhalte in die Outbox legen (PLAN §4 „Regel", D6, D28, D30, D34).
// WHY: hier: Teilen-Ziel, Kachel, Dateiauswahl und Knopf in der App liefern alle dasselbe – Dateien oder Text – und gehen durch genau diesen Eingang.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/filename.dart';
import 'package:simpleshare/core/publiclink/zip_writer.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';

/// Wenn das System keinen Typ nennt.
const String unknownMime = 'application/octet-stream';

/// Eine Datei, die die Plattform in einen eigenen Zwischenordner kopiert hat.
class IncomingFile {
  const IncomingFile({required this.path, required this.name, required this.mime});

  final String path;
  final String name;

  /// `null` = das System kennt den Typ nicht.
  final String? mime;
}

sealed class Shared {
  const Shared();
}

final class SharedFiles extends Shared {
  const SharedFiles(this.files, {this.fromClipboard = false, this.skipped = 0});

  /// Leer nur, wenn [skipped] > 0 (alles ausgelassen).
  final List<IncomingFile> files;

  /// Einträge, die die Plattform nicht übernehmen konnte (Ordner, gesperrt, Pfad zu lang).
  final int skipped;

  /// Bild aus der Zwischenablage (PLAN D14): der Empfänger bekommt es zum Kopieren.
  final bool fromClipboard;
}

final class SharedText extends Shared {
  const SharedText(this.text);

  final String text;
}

/// Empfänger, der ohne Liste feststeht.  `null` = Empfängerliste zeigen (PLAN D6).
/// [shortcutDeviceId] = im Teilen-Dialog des Systems wurde direkt ein Gerät gewählt (PLAN D34).
SendTarget? presetTarget(Shared shared, AppSettings settings, {required String? shortcutDeviceId}) {
  if (shortcutDeviceId != null) {
    return SendToDevices(<String>[shortcutDeviceId]);
  }
  return switch (shared) {
    SharedText() => settings.textAsksRecipient ? null : const SendToAll(),
    SharedFiles(:final bool fromClipboard) =>
      fromClipboard && !settings.textAsksRecipient ? const SendToAll() : null,
  };
}

/// Legt alles in die Outbox und räumt die Zwischenkopien weg.  Liefert die IDs der Elemente.
Future<List<String>> enqueueShared(
  LocalStore store,
  Shared shared, {
  required SendTarget? target,
  Clock clock = systemClock,
}) async {
  switch (shared) {
    case SharedText(:final String text):
      return <String>[await enqueueText(store, text, target: target, clock: clock)];
    case SharedFiles(:final List<IncomingFile> files, :final bool fromClipboard):
      final String? batchId = files.length > 1 ? randomId() : null;
      final List<String> ids = <String>[];
      for (final IncomingFile incoming in files) {
        final File file = File(incoming.path);
        ids.add(
          await enqueueFile(
            store,
            data: file.openRead(),
            name: sanitizeFileName(incoming.name),
            mime: incoming.mime ?? unknownMime,
            target: target,
            batchId: batchId,
            clipboard: fromClipboard,
            clock: clock,
          ),
        );
        await file.delete();
      }
      return ids;
  }
}

/// Trennt Dateien über [maxBytes] ab (PLAN D8: Höchstgröße auf dem Direktweg) und löscht deren
/// Zwischenkopie.
/// [rest] = was gesendet werden kann (`null` = nichts); [tooLarge] = Namen der abgelehnten.
/// WHY schon hier: sonst wird die Datei erst kopiert und geprüft und scheitert danach ohne Grund.
Future<({Shared? rest, List<String> tooLarge})> dropTooLarge(Shared shared, int maxBytes) async {
  switch (shared) {
    case SharedText():
      return (rest: shared, tooLarge: const <String>[]);
    case SharedFiles(:final List<IncomingFile> files, :final bool fromClipboard):
      final List<IncomingFile> fits = <IncomingFile>[];
      final List<String> tooLarge = <String>[];
      for (final IncomingFile f in files) {
        final File file = File(f.path);
        if (await file.length() > maxBytes) {
          tooLarge.add(sanitizeFileName(f.name));
          await file.delete();
        } else {
          fits.add(f);
        }
      }
      return (
        rest: fits.isEmpty ? null : SharedFiles(fits, fromClipboard: fromClipboard),
        tooLarge: tooLarge,
      );
  }
}

/// „Als ZIP senden“ (PLAN D43): ersetzt die Elemente [itemIds] (noch ohne Empfänger) durch EIN
/// Element mit allen Dateien als ZIP.  Liefert dessen ID.
/// Wirft [ZipTooLargeException] über [maxBytes] bzw. den Grenzen eines ZIP; dann bleiben die
/// Originale unverändert.  [workDir]: Ort für das ZIP vor dem Einreihen.
/// WHY über die Outbox: danach läuft jedes Ziel (Gerät, Link, Browser) wie bei einer Datei.
Future<String> packOutboxAsZip(
  LocalStore store,
  List<String> itemIds, {
  required int maxBytes,
  required Directory workDir,
  required Clock clock,
}) async {
  final List<ZipInput> inputs = <ZipInput>[
    for (final String id in itemIds)
      ZipInput(
        path: store.outboxPayload(id).path,
        name: (await store.outboxEntry(id))?.meta.name ?? (throw StateError('Kein Eintrag $id')),
      ),
  ];
  final List<ZipEntrySource> entries = await collectZipEntries(inputs);
  final File zip = File(p.join(workDir.path, 'pack-${randomId()}.zip'));
  try {
    if (await writeZip(entries, zip) > maxBytes) {
      throw const ZipTooLargeException('über der Höchstgröße');
    }
    final String id = await enqueueOwnedFile(
      store,
      file: zip,
      name: zipNameAt(clock()),
      mime: zipMime,
      clock: clock,
    );
    try {
      for (final String old in itemIds) {
        await store.removeOutbox(old);
      }
    } on Object {
      // WHY: sonst läge das ZIP ohne Empfänger neben (teils gelöschten) Originalen.
      await store.removeOutbox(id);
      rethrow;
    }
    return id;
  } finally {
    if (await zip.exists()) {
      await zip.delete();
    }
  }
}

/// Nutzer hat die Empfängerliste ohne Auswahl geschlossen → nichts senden.
Future<void> discardUnsent(LocalStore store, List<String> itemIds) async {
  for (final String id in itemIds) {
    if ((await store.outboxEntry(id))?.meta.target == null) {
      await store.removeOutbox(id);
    }
  }
}
