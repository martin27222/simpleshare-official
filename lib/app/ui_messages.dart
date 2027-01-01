// WHAT: Kurze Rückmeldungen der Ablaufsteuerung an die Oberfläche (Hinweis, Rückfrage, Fehler).
// WHY: eigene Datei: die Steuerung entscheidet, welche; die Oberfläche wählt nur Text und Form.

import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';

/// Kurze Rückmeldung an die Oberfläche.
sealed class UiMessage {
  const UiMessage();
}

final class ClipboardEmpty extends UiMessage {
  const ClipboardEmpty();
}

/// Dateien wurden gewählt, aber keine ließ sich übernehmen (Plattform lieferte eine leere Liste).
/// Aus Ablage, Leiste oder Zwischenablage ließen sich [count] Einträge nicht übernehmen.
final class FilesSkipped extends UiMessage {
  const FilesSkipped(this.count);

  final int count;
}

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
