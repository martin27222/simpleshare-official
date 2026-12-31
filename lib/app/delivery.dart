// WHAT: Was mit einem fertig empfangenen Element geschieht (PLAN D11, D12, D29, D31).
// WHY: rein: die Regel ist testbar; `Deliverer` führt das Ergebnis nur aus.

import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/filename.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

/// Name für Text, der als Datei gespeichert wird (Text hat keinen Dateinamen).
const String textFileName = 'text.txt';

sealed class Delivery {
  const Delivery();
}

/// Text sofort in die Zwischenablage (PLAN D12).
final class CopyText extends Delivery {
  const CopyText();
}

/// Wartet auf „Kopieren" (PLAN D12: Bild; Text, wenn „automatisch kopieren" aus ist).
final class OfferCopy extends Delivery {
  const OfferCopy();
}

final class SaveAs extends Delivery {
  const SaveAs(this.target, this.name);

  final SaveTarget target;

  /// Bereinigt (PLAN D26): ohne Pfad, ohne Steuerzeichen.
  final String name;
}

/// Speicherort wird beim Empfang erfragt (Einstellung „Immer fragen").
final class AskPlace extends Delivery {
  const AskPlace(this.name);

  final String name;
}

/// Muss der Nutzer ein fertig empfangenes Element erst annehmen (Plan F_freunde E10)?
/// Von eigenen Geräten nie.  Von allen anderen (Freund, auch ein inzwischen entfernter) ja, außer
/// beim Freund steht „Immer annehmen“ oder der Nutzer hat schon angenommen.
/// WHY „nicht aus der Gruppe“ statt „ist Freund“: ein entfernter Freund darf nicht ungefragt
/// speichern.
bool needsAcceptance({
  required bool fromGroup,
  required bool alwaysAccept,
  required bool accepted,
}) => !fromGroup && !alwaysAccept && !accepted;

bool _isText(Manifest m) => m.kind == ItemKind.text || m.kind == ItemKind.link;

/// Bild oder Video: darf in die Galerie (PLAN D31).
bool isMedia(Manifest m) => m.mime.startsWith('image/') || m.mime.startsWith('video/');

/// [autoCopy]: darf Text ungefragt in die Zwischenablage (eigenes Gerät oder vom Nutzer gerade
/// angenommen).  WHY: mit „Immer annehmen“ könnte ein Freund sonst still eine kopierte IBAN
/// überschreiben; dort nur „Kopieren“ anbieten.
Delivery deliveryFor(Manifest manifest, AppSettings settings, {required bool autoCopy}) {
  if (manifest.clipboard && _isText(manifest) && manifest.size <= config.clipboardMaxTextBytes) {
    return settings.copyTextAutomatically && autoCopy ? const CopyText() : const OfferCopy();
  }
  if (manifest.clipboard && manifest.kind == ItemKind.image && settings.offerImageCopy) {
    return const OfferCopy();
  }
  final String name = _isText(manifest) && manifest.name.isEmpty
      ? textFileName
      : sanitizeFileName(manifest.name);
  final bool media = isMedia(manifest);
  final SavePlace place = media ? settings.mediaPlace : settings.filePlace;
  return switch (place) {
    SavePlace.ask => AskPlace(name),
    SavePlace.gallery => SaveAs(const SaveToGallery(), name),
    SavePlace.downloads => SaveAs(const SaveToDownloads(), name),
    SavePlace.folder => SaveAs(
      SaveToFolder(settings.targetFolder ?? (throw StateError('Eigener Ordner fehlt'))),
      name,
    ),
  };
}

/// Wahl beim Empfang in dieser Reihenfolge: Galerie, Downloads, zuletzt gewählter eigener Ordner.
/// „Anderer Ordner…" bietet die Oberfläche immer zusätzlich an.
/// [gallery]: Bild/Video UND die Plattform hat eine Galerie ([hasGallery]).
List<SaveTarget> placeChoices(AppSettings settings, {required bool gallery}) => <SaveTarget>[
  if (gallery) const SaveToGallery(),
  const SaveToDownloads(),
  if (settings.lastFolder case final String folder) SaveToFolder(folder),
];

/// Ein nicht abgeholtes „Kopieren"-Angebot verfällt wie eine gefüllte Zwischenablage (PLAN D29).
/// WHY: sensible Texte sollen nirgends liegen bleiben – auch nicht im Eingang.
/// [since]: Empfang, bei Freunden der Moment des Annehmens (die Wartezeit davor zählt nicht).
bool copyOfferExpired(DateTime? since, DateTime now) => switch (since) {
  null => false,
  final DateTime t => now.difference(t) >= config.clipboardClearAfter,
};

/// Unbeantwortete Frage „Annehmen“ verfallen (config.friendAcceptWait)?
bool acceptWaitExpired(InboxEntry entry, DateTime now) => switch (entry.receivedAt) {
  null => false,
  final DateTime t => now.difference(t) >= config.friendAcceptWait,
};

/// Schlüssel für Hinweise: Elemente eines Stapels teilen sich einen (PLAN D30).
String noticeKey(Manifest manifest) => manifest.batchId ?? manifest.itemId;
