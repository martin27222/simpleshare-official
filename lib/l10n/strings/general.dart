// WHAT: Texte: Allgemeines, Fehler-Einstellungen (UX E4), Rückmeldungen – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _General {
  // --- Allgemein ---
  String get cancel;
  String get ok;
  String get back;
  String get never;
  String get on;
  String get off;

  /// Echter Fehler (UX E1): was passiert ist, was zu tun ist, Fehlernummer.
  String failedWithCode(String code);
  String get reload;
  String get copyErrorLog;
  String get errorLogCopied;

  // --- Einstellungen › Fehler (UX E4) ---
  String get errorsSection;
  String get errorLogTitle;
  String errorLogState(int count);
  String get debugLogTitle;
  String debugLogState({required bool on, required bool tomorrow, required String clock});
  String get logClear;
  String get logCopied;
  String logCleared(String title);
  String get logsInfoTitle;
  String get logsInfo;

  // --- Rückmeldungen ---
  String get clipboardEmpty;
  String get clipboardEmptyOrImage;
  String filesSkipped(int n);
  String get pickedFilesUnreadable;
  String get notSetUp;

  // --- Link für andere (PLAN_PUBLIC_LINKS) ---
  String bytes(int n);
  String get shareAsLink;
  String get shareAsLinkHint;
}

mixin _GeneralDe on Strings {
  @override
  String get cancel => 'Abbrechen';
  @override
  String get ok => 'OK';
  @override
  String get back => 'Zurück';
  @override
  String get never => 'nie';
  @override
  String get on => 'An';
  @override
  String get off => 'Aus';
  @override
  String failedWithCode(String code) =>
      'Das hat nicht geklappt.  Noch einmal versuchen.  (Fehler $code)';
  @override
  String get reload => 'Neu laden';
  @override
  String get copyErrorLog => 'Fehlerprotokoll kopieren';
  @override
  String get errorLogCopied => 'Fehlerprotokoll kopiert (ohne Inhalte, Namen und Adressen).';
  @override
  String get errorsSection => 'Fehler';
  @override
  String get errorLogTitle => 'Fehlerprotokoll';
  @override
  String errorLogState(int count) =>
      '${count == 1 ? '1 Eintrag' : '$count Einträge'} · ${config.errorLogMaxAge.inDays} Tage';
  @override
  String get debugLogTitle => 'Debug-Log';
  @override
  String debugLogState({required bool on, required bool tomorrow, required String clock}) =>
      on ? 'An bis ${tomorrow ? 'morgen ' : ''}$clock' : 'Aus';
  @override
  String get logClear => 'Leeren';
  @override
  String get logCopied => 'Kopiert (ohne Inhalte, Namen und Adressen).';
  @override
  String logCleared(String title) => '$title geleert.';
  @override
  String get logsInfoTitle => 'Fehler und Debug-Log';
  @override
  String get logsInfo =>
      'Beide liegen nur auf diesem Gerät, werden nie synchronisiert und enthalten keine Inhalte, '
      'Namen oder Adressen.  Fehlerprotokoll: ${config.errorLogMaxAge.inDays} Tage, höchstens '
      '${config.errorLogMaxEntries} Einträge.  Debug-Log: ${config.debugLogDuration.inHours} '
      'Stunden an, danach aus und gelöscht, höchstens ${config.debugLogMaxBytes ~/ 1000000} MB.  '
      '„Kopieren" legt den Text mit App-Version und Gerätetyp in die Zwischenablage, z. B. für '
      'eine Fehlermeldung.';
  @override
  String get clipboardEmpty => 'Zwischenablage ist leer';
  @override
  String get clipboardEmptyOrImage =>
      'Zwischenablage ist leer oder enthält ein Bild. Bilder bitte als Datei senden.';
  @override
  String filesSkipped(int n) =>
      '$n ${n == 1 ? 'Element' : 'Elemente'} nicht übernommen (Ordner, gesperrt oder Pfad zu lang).';
  @override
  String get pickedFilesUnreadable => 'Die gewählten Dateien ließen sich nicht übernehmen.';
  @override
  String get notSetUp => 'Erst einrichten, dann teilen.  Das Geteilte wurde verworfen.';
  @override
  String bytes(int n) => _bytes(n, ',');
  @override
  String get shareAsLink => 'Link (WebDAV)';
  @override
  String get shareAsLinkHint => 'Verschlüsselter Link zum Öffnen im Browser';
}

mixin _GeneralEn on Strings {
  @override
  String get cancel => 'Cancel';
  @override
  String get ok => 'OK';
  @override
  String get back => 'Back';
  @override
  String get never => 'never';
  @override
  String get on => 'On';
  @override
  String get off => 'Off';
  @override
  String failedWithCode(String code) => 'That did not work.  Try again.  (Error $code)';
  @override
  String get reload => 'Reload';
  @override
  String get copyErrorLog => 'Copy error log';
  @override
  String get errorLogCopied => 'Error log copied (without contents, names or addresses).';
  @override
  String get errorsSection => 'Errors';
  @override
  String get errorLogTitle => 'Error log';
  @override
  String errorLogState(int count) =>
      '${count == 1 ? '1 entry' : '$count entries'} · ${config.errorLogMaxAge.inDays} days';
  @override
  String get debugLogTitle => 'Debug log';
  @override
  String debugLogState({required bool on, required bool tomorrow, required String clock}) =>
      on ? 'On until ${tomorrow ? 'tomorrow ' : ''}$clock' : 'Off';
  @override
  String get logClear => 'Clear';
  @override
  String get logCopied => 'Copied (without contents, names or addresses).';
  @override
  String logCleared(String title) => '$title cleared.';
  @override
  String get logsInfoTitle => 'Errors and debug log';
  @override
  String get logsInfo =>
      'Both stay on this device only, are never synced and hold no contents, names or '
      'addresses.  Error log: ${config.errorLogMaxAge.inDays} days, at most '
      '${config.errorLogMaxEntries} entries.  Debug log: on for ${config.debugLogDuration.inHours} '
      'hours, then off and deleted, at most ${config.debugLogMaxBytes ~/ 1000000} MB.  '
      '"Copy" puts the text with app version and device type on the clipboard, e.g. for an '
      'error report.';
  @override
  String get clipboardEmpty => 'Clipboard is empty';
  @override
  String get clipboardEmptyOrImage =>
      'Clipboard is empty or holds an image. Please send images as a file.';
  @override
  String filesSkipped(int n) =>
      '$n ${n == 1 ? 'item' : 'items'} not taken (folder, locked or path too long).';
  @override
  String get pickedFilesUnreadable => 'The chosen files could not be read.';
  @override
  String get notSetUp => 'Set up first, then share.  The shared content was discarded.';
  @override
  String bytes(int n) => _bytes(n, '.');
  @override
  String get shareAsLink => 'Link (WebDAV)';
  @override
  String get shareAsLinkHint => 'Encrypted link to open in a browser';
}
