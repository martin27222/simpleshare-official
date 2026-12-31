// WHAT: Texte: Größengrenzen und Links für andere (PLAN_PUBLIC_LINKS) – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Links {
  String get linkNotSetUp;
  String tooLarge(String names, String max);
  String zipTooLarge(String max);
  String get setDirectMax;
  String get setDirectMaxHint;
  String get setWebdavMax;
  String get setWebdavMaxHint;
  String get setBrowserMax;
  String get setBrowserMaxHint;
  String get directOnly;
  String get cancelling;
  String failure(FailureReason reason);
  String get myLinks;
  String get noLinks;
  String get linkFiles;
  String get linkClipboard;
  String get linkPacking;
  String linkUploading(String name, int done, int total);
  String linkReady(String until);
  String linkFailed(LinkFailure reason, String? code);
  String get largeLinkTitle;
  String largeLinkBody(String name, String size);
  String get upload;
  String get share;
  String get revoke;
  String linkRevoked(String name);
  String get linkElsewhere;
  String linkLine(String size, String until);
  String get linkCopied;
  String get linkQr;
  String get linkSection;
  String get linkAccountHint;
}

mixin _LinksDe on Strings {
  @override
  String get linkNotSetUp => 'Link für andere ist noch nicht eingerichtet (Einstellungen).';
  @override
  String tooLarge(String names, String max) => 'Zu groß, nicht gesendet: $names (max. $max)';
  @override
  String zipTooLarge(String max) =>
      'ZIP zu groß, nicht gesendet (max. $max).  Ohne Häkchen erneut wählen.';
  @override
  String get setDirectMax => 'Höchstgröße je Datei';
  @override
  String get setDirectMaxHint => 'Über WLAN und Tailscale; Größeres wird nicht angenommen';
  @override
  String get setWebdavMax => 'Höchstgröße über WebDAV';
  @override
  String get setWebdavMaxHint => 'Größeres wartet auf WLAN oder Tailscale';
  @override
  String get setBrowserMax => 'Größte Datei an Browser';
  @override
  String get setBrowserMaxHint => 'Person in der Nähe: der Browser hält die Datei im Speicher';
  @override
  String get directOnly => 'Zu groß für WebDAV · wartet auf WLAN oder Tailscale';
  @override
  String get cancelling => 'Wird abgebrochen …';
  @override
  String failure(FailureReason reason) => switch (reason) {
    FailureReason.tooLarge => 'zu groß',
    FailureReason.notSendable => 'Empfänger unbekannt oder Name ungültig',
    FailureReason.sourceMissing => 'Datei fehlt oder wurde inzwischen verändert',
    FailureReason.damaged => 'Daten beschädigt oder verändert angekommen',
  };
  @override
  String get myLinks => 'Meine Links';
  @override
  String get noLinks => 'Keine gültigen Links.';
  @override
  String get linkFiles => 'Dateien als Link';
  @override
  String get linkClipboard => 'Zwischenablage als Link';
  @override
  String get linkPacking => 'Link wird vorbereitet …';
  @override
  String linkUploading(String name, int done, int total) => 'Lädt hoch: $name ($done/$total)';
  @override
  String linkReady(String until) => 'Link kopiert.  Gültig bis $until.';
  @override
  String linkFailed(LinkFailure reason, String? code) => switch (reason) {
    LinkFailure.tooLarge => 'Zu groß für einen Link (höchstens 4 GB).',
    LinkFailure.failed => 'Link gescheitert.  Noch einmal versuchen.  (Fehler $code)',
  };
  @override
  String get largeLinkTitle => 'Großer Link';
  @override
  String largeLinkBody(String name, String size) =>
      '$name ist $size groß.  Das Hochladen dauert entsprechend und belegt Platz auf dem Server.';
  @override
  String get upload => 'Hochladen';
  @override
  String get share => 'Teilen';
  @override
  String get revoke => 'Widerrufen';
  @override
  String linkRevoked(String name) =>
      'Link zu „$name" widerrufen.  Die Daten werden vom Server gelöscht; der Link geht nicht mehr.';
  @override
  String get linkElsewhere =>
      'Liegt unter der öffentlichen Adresse eines anderen Geräts; nur dort widerrufbar.';
  @override
  String linkLine(String size, String until) => '$size · gültig bis $until';
  @override
  String get linkCopied => 'Link kopiert';
  @override
  String get linkQr => 'QR-Code zeigen';
  @override
  String get linkSection => 'Link für andere';
  @override
  String get linkAccountHint =>
      'Konto für den Upload der Links (z. B. Fastmail mit Website).  Darf ein anderes sein als '
      'der Server der Gruppe.';
}

mixin _LinksEn on Strings {
  @override
  String get linkNotSetUp => 'Link for others is not set up yet (Settings).';
  @override
  String tooLarge(String names, String max) => 'Too large, not sent: $names (max. $max)';
  @override
  String zipTooLarge(String max) =>
      'ZIP too large, not sent (max. $max). Choose again without the tick.';
  @override
  String get setDirectMax => 'Maximum file size';
  @override
  String get setDirectMaxHint => 'Via Wi-Fi and Tailscale; larger files are refused';
  @override
  String get setWebdavMax => 'Maximum size via WebDAV';
  @override
  String get setWebdavMaxHint => 'Larger files wait for Wi-Fi or Tailscale';
  @override
  String get setBrowserMax => 'Largest file to a browser';
  @override
  String get setBrowserMaxHint => 'Someone nearby: the browser keeps the file in memory';
  @override
  String get directOnly => 'Too large for WebDAV · waiting for Wi-Fi or Tailscale';
  @override
  String get cancelling => 'Cancelling …';
  @override
  String failure(FailureReason reason) => switch (reason) {
    FailureReason.tooLarge => 'too large',
    FailureReason.notSendable => 'unknown recipient or invalid name',
    FailureReason.sourceMissing => 'file missing or changed meanwhile',
    FailureReason.damaged => 'data arrived damaged or altered',
  };
  @override
  String get myLinks => 'My links';
  @override
  String get noLinks => 'No valid links.';
  @override
  String get linkFiles => 'Files as link';
  @override
  String get linkClipboard => 'Clipboard as link';
  @override
  String get linkPacking => 'Preparing link …';
  @override
  String linkUploading(String name, int done, int total) => 'Uploading: $name ($done/$total)';
  @override
  String linkReady(String until) => 'Link copied.  Valid until $until.';
  @override
  String linkFailed(LinkFailure reason, String? code) => switch (reason) {
    LinkFailure.tooLarge => 'Too large for a link (at most 4 GB).',
    LinkFailure.failed => 'Link failed.  Try again.  (Error $code)',
  };
  @override
  String get largeLinkTitle => 'Large link';
  @override
  String largeLinkBody(String name, String size) =>
      '$name is $size.  Uploading takes a while and uses space on the server.';
  @override
  String get upload => 'Upload';
  @override
  String get share => 'Share';
  @override
  String get revoke => 'Revoke';
  @override
  String linkRevoked(String name) =>
      'Link to "$name" revoked.  The data is deleted from the server; the link stops working.';
  @override
  String get linkElsewhere =>
      "Lives under another device's public address; can only be revoked there.";
  @override
  String linkLine(String size, String until) => '$size · valid until $until';
  @override
  String get linkCopied => 'Link copied';
  @override
  String get linkQr => 'Show QR code';
  @override
  String get linkSection => 'Link for others';
  @override
  String get linkAccountHint =>
      'Account for uploading links (e.g. Fastmail with website).  May differ from the group '
      'server.';
}
