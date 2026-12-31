// WHAT: Texte: Benachrichtigungen und Menü – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Notices {
  // --- Benachrichtigungen ---
  String get serviceTitle;
  String get serviceText;

  /// Menü in der Menüleiste (macOS).
  String get menuOpen;
  String get menuQuit;
  NoticeText notice(Notice notice);

  /// WHY eigene Funktion: hält [notice] unter der Komplexitätsgrenze (cc § Hook lint.py).
  String _oneOrMany(int count, String one, String many) => count == 1 ? one : many;
}

mixin _NoticesDe on Strings {
  @override
  String get serviceTitle => 'SimpleShare empfängt';
  @override
  String get serviceText => 'Direkter Empfang im Hintergrund ist an.';
  @override
  String get menuOpen => 'SimpleShare öffnen';
  @override
  String get menuQuit => 'Beenden';

  @override
  NoticeText notice(Notice notice) => switch (notice) {
    ItemsSaved(:final String sender, :final ItemKind kind, :final int count) => NoticeText(
      _oneOrMany(
        count,
        '${this.kind(kind, clipboard: false)} gespeichert',
        '$count Elemente gespeichert',
      ),
      from(sender),
    ),
    DownloadOffered(:final String sender, :final ItemKind kind, :final int count) => NoticeText(
      _oneOrMany(
        count,
        '${this.kind(kind, clipboard: false)} liegt bereit',
        '$count Elemente liegen bereit',
      ),
      '${from(sender)} – tippen zum Herunterladen',
    ),
    TextCopied(:final String sender) => NoticeText('Text kopiert', from(sender)),
    CopyOffered(:final String sender, :final ItemKind kind) => NoticeText(
      '${this.kind(kind, clipboard: true)} empfangen',
      '${from(sender)} – tippen zum Kopieren',
    ),
    SaveFailed(:final String sender) => NoticeText(
      'Speichern fehlgeschlagen',
      '${from(sender)} – wird beim nächsten Abruf erneut versucht',
    ),
    PlaceRequested(:final String sender, :final ItemKind kind, :final int count) => NoticeText(
      _oneOrMany(
        count,
        '${this.kind(kind, clipboard: false)} empfangen',
        '$count Elemente empfangen',
      ),
      '${from(sender)} – tippen, um den Speicherort zu wählen',
    ),
    DeviceWaiting(:final String name) => NoticeText(newDevice, '$name – tippen zum Prüfen'),
    LargeWaiting(:final HeldWay way) => NoticeText(
      'Großes Element wartet auf WLAN',
      'Tippen, um es trotzdem über ${heldWayName(way)} zu senden',
    ),
    FriendItemWaiting(:final String sender, :final ItemKind kind, :final int size) => NoticeText(
      friendAsks(sender, kind, bytes(size)),
      'Tippen zum Annehmen oder Ablehnen',
    ),
    LinkTampered(:final int count) => NoticeText(
      _oneOrMany(count, 'Link widerrufen', '$count Links widerrufen'),
      'Die Seite auf dem Server war verändert.',
    ),
  };
}

mixin _NoticesEn on Strings {
  @override
  String get serviceTitle => 'SimpleShare is receiving';
  @override
  String get serviceText => 'Direct receiving in background is on.';
  @override
  String get menuOpen => 'Open SimpleShare';
  @override
  String get menuQuit => 'Quit';

  @override
  NoticeText notice(Notice notice) => switch (notice) {
    ItemsSaved(:final String sender, :final ItemKind kind, :final int count) => NoticeText(
      _oneOrMany(count, '${this.kind(kind, clipboard: false)} saved', '$count items saved'),
      from(sender),
    ),
    DownloadOffered(:final String sender, :final ItemKind kind, :final int count) => NoticeText(
      _oneOrMany(count, '${this.kind(kind, clipboard: false)} is ready', '$count items are ready'),
      '${from(sender)} – tap to download',
    ),
    TextCopied(:final String sender) => NoticeText('Text copied', from(sender)),
    CopyOffered(:final String sender, :final ItemKind kind) => NoticeText(
      '${this.kind(kind, clipboard: true)} received',
      '${from(sender)} – tap to copy',
    ),
    SaveFailed(:final String sender) => NoticeText(
      'Saving failed',
      '${from(sender)} – will be retried at the next fetch',
    ),
    PlaceRequested(:final String sender, :final ItemKind kind, :final int count) => NoticeText(
      _oneOrMany(count, '${this.kind(kind, clipboard: false)} received', '$count items received'),
      '${from(sender)} – tap to choose where to save',
    ),
    DeviceWaiting(:final String name) => NoticeText(newDevice, '$name – tap to check'),
    LargeWaiting(:final HeldWay way) => NoticeText(
      'Large item waiting for Wi-Fi',
      'Tap to send it via ${heldWayName(way)} anyway',
    ),
    FriendItemWaiting(:final String sender, :final ItemKind kind, :final int size) => NoticeText(
      friendAsks(sender, kind, bytes(size)),
      'Tap to accept or decline',
    ),
    LinkTampered(:final int count) => NoticeText(
      _oneOrMany(count, 'Link revoked', '$count links revoked'),
      'The page on the server had been altered.',
    ),
  };
}
