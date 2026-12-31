// WHAT: Texte: Aktivität: Fortschritt, Weg, Dauer, Größen – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Activity {
  // --- Aktivität (Fortschritt, Weg, Dauer) ---
  String get preparing;
  String sendingPct(int percent);
  String receivingPct(int percent);
  String pausedPct(int percent);
  String waitingForPickup(String names);
  String get arrived;
  String way(TransferWay way);
  String duration(Duration d);
  String speed(int bytes, Duration d);

  /// Aktuelle Geschwindigkeit („23,1 MB/s“).
  String rate(double bytesPerSecond);
  String batchTitle(int count);

  /// Ausgang: bei wem angekommen, zu wem noch unterwegs (Namen, schon verbunden).
  String outboxProgress({required String arrived, required String pending});
  String get choosePlace;
  String placeSheetTitle(int count, String sender);
  String get placeGallery;
  String get placeDownloads;
  String lastFolderChoice(String label);
  String get otherFolder;
  String kind(ItemKind kind, {required bool clipboard});

  /// Tooltip des „X" an laufenden und wartenden Übertragungen.
  String get cancelTransfer;

  /// [sent] = eigenes Element (Gegenseite = Empfänger), sonst empfangen (Gegenseite = Absender).
  String outcome(HistoryOutcome outcome, {required bool sent});
  String from(String sender);
  String to(String peers);
  String get unknownDevice;
}

mixin _ActivityDe on Strings {
  @override
  String get preparing => 'Wird vorbereitet';
  @override
  String sendingPct(int percent) => 'Wird gesendet · $percent %';
  @override
  String receivingPct(int percent) => 'Wird empfangen · $percent %';
  @override
  String pausedPct(int percent) => 'Unterbrochen · $percent %';
  @override
  String waitingForPickup(String names) => 'Auf dem Server · wartet auf $names';
  @override
  String get arrived => 'Angekommen';
  @override
  String way(TransferWay way) => switch (way) {
    TransferWay.wifi => wifi,
    TransferWay.tailnet => tailnet,
    TransferWay.webdav => webdav,
  };
  @override
  String duration(Duration d) => _duration(d, ',');
  @override
  String speed(int bytes, Duration d) => _speed(bytes, d, ',');
  @override
  String rate(double bytesPerSecond) => '${_bytes(bytesPerSecond.round(), ',')}/s';
  @override
  String batchTitle(int count) => '$count Dateien';
  @override
  String outboxProgress({required String arrived, required String pending}) =>
      switch ((arrived.isEmpty, pending.isEmpty)) {
        (true, _) => 'Unterwegs zu $pending',
        (false, true) => 'Angekommen bei $arrived',
        (false, false) => 'Angekommen bei $arrived · noch unterwegs zu $pending',
      };
  @override
  String get choosePlace => 'Speicherort wählen';
  @override
  String placeSheetTitle(int count, String sender) =>
      count == 1 ? 'Wohin speichern? (von $sender)' : 'Wohin speichern? ($count von $sender)';
  @override
  String get placeGallery => 'Galerie';
  @override
  String get placeDownloads => 'Downloads-Ordner';
  @override
  String lastFolderChoice(String label) => 'Zuletzt gewählt: $label';
  @override
  String get otherFolder => 'Anderer Ordner …';
  @override
  String kind(ItemKind kind, {required bool clipboard}) => switch (kind) {
    ItemKind.file => 'Datei',
    ItemKind.text => clipboard ? 'Zwischenablage-Text' : 'Text',
    ItemKind.link => 'Link',
    ItemKind.image => clipboard ? 'Zwischenablage-Bild' : 'Bild',
  };
  @override
  String get cancelTransfer => 'Abbrechen';
  @override
  String outcome(HistoryOutcome outcome, {required bool sent}) => switch (outcome) {
    HistoryOutcome.received => 'empfangen',
    HistoryOutcome.delivered => 'angekommen',
    HistoryOutcome.expired => 'Frist abgelaufen',
    HistoryOutcome.removed => 'vom Server entfernt',
    HistoryOutcome.failed => 'fehlgeschlagen',
    HistoryOutcome.cancelled => 'abgebrochen',
    HistoryOutcome.cancelledByPeer =>
      sent ? 'vom Empfänger abgebrochen' : 'vom Absender abgebrochen',
  };
  @override
  String from(String sender) => 'von $sender';
  @override
  String to(String peers) => 'an $peers';
  @override
  String get unknownDevice => 'unbekanntes Gerät';
}

mixin _ActivityEn on Strings {
  @override
  String get preparing => 'Preparing';
  @override
  String sendingPct(int percent) => 'Sending · $percent %';
  @override
  String receivingPct(int percent) => 'Receiving · $percent %';
  @override
  String pausedPct(int percent) => 'Interrupted · $percent %';
  @override
  String waitingForPickup(String names) => 'On the server · waiting for $names';
  @override
  String get arrived => 'Arrived';
  @override
  String way(TransferWay way) => switch (way) {
    TransferWay.wifi => wifi,
    TransferWay.tailnet => tailnet,
    TransferWay.webdav => webdav,
  };
  @override
  String duration(Duration d) => _duration(d, '.');
  @override
  String speed(int bytes, Duration d) => _speed(bytes, d, '.');
  @override
  String rate(double bytesPerSecond) => '${_bytes(bytesPerSecond.round(), '.')}/s';
  @override
  String batchTitle(int count) => '$count files';
  @override
  String outboxProgress({required String arrived, required String pending}) =>
      switch ((arrived.isEmpty, pending.isEmpty)) {
        (true, _) => 'On its way to $pending',
        (false, true) => 'Arrived at $arrived',
        (false, false) => 'Arrived at $arrived · still on its way to $pending',
      };
  @override
  String get choosePlace => 'Choose where to save';
  @override
  String placeSheetTitle(int count, String sender) =>
      count == 1 ? 'Save where? (from $sender)' : 'Save where? ($count from $sender)';
  @override
  String get placeGallery => 'Gallery';
  @override
  String get placeDownloads => 'Downloads folder';
  @override
  String lastFolderChoice(String label) => 'Last chosen: $label';
  @override
  String get otherFolder => 'Other folder …';
  @override
  String kind(ItemKind kind, {required bool clipboard}) => switch (kind) {
    ItemKind.file => 'File',
    ItemKind.text => clipboard ? 'Clipboard text' : 'Text',
    ItemKind.link => 'Link',
    ItemKind.image => clipboard ? 'Clipboard image' : 'Image',
  };
  @override
  String get cancelTransfer => 'Cancel';
  @override
  String outcome(HistoryOutcome outcome, {required bool sent}) => switch (outcome) {
    HistoryOutcome.received => 'received',
    HistoryOutcome.delivered => 'arrived',
    HistoryOutcome.expired => 'deadline passed',
    HistoryOutcome.removed => 'removed from server',
    HistoryOutcome.failed => 'failed',
    HistoryOutcome.cancelled => 'cancelled',
    HistoryOutcome.cancelledByPeer => sent ? 'cancelled by recipient' : 'cancelled by sender',
  };
  @override
  String from(String sender) => 'from $sender';
  @override
  String to(String peers) => 'to $peers';
  @override
  String get unknownDevice => 'unknown device';
}

/// Größe mit einer Nachkommastelle in Dezimal-Einheiten (wie Dateimanager und Fastmail).
String _bytes(int n, String decimal) {
  const List<String> units = <String>['B', 'kB', 'MB', 'GB'];
  double value = n.toDouble();
  int unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final String number = unit == 0 ? '$n' : value.toStringAsFixed(1).replaceAll('.', decimal);
  return '$number ${units[unit]}';
}

/// „0,8 s“, „12 s“, „2 min 5 s“.  WHY eine Nachkommastelle nur unter 10 s: darüber zählt sie nicht.
String _duration(Duration d, String decimal) {
  final int ms = d.inMilliseconds;
  if (ms < 10000) {
    return '${(ms / 1000).toStringAsFixed(1).replaceAll('.', decimal)} s';
  }
  final int seconds = (ms / 1000).round();
  return seconds < 60 ? '$seconds s' : '${seconds ~/ 60} min ${seconds % 60} s';
}

/// Durchsatz („4,1 MB/s“); unter 1 ms Dauer gibt es keinen sinnvollen Wert.
String _speed(int bytes, Duration d, String decimal) =>
    d.inMilliseconds <= 0 ? '–' : '${_bytes((bytes * 1000 / d.inMilliseconds).round(), decimal)}/s';
