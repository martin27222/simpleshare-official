// WHAT: Texte: Startbildschirm und Empfängerliste – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Start {
  // --- Start ---
  String get sendFile;
  String get sendClipboard;
  String get syncNow;
  String get devices;
  String get settings;
  String get setTheme;
  String themeName(ThemeChoice choice);
  String get licenses;
  String lastSync(String time, SyncStop stop);
  String get noSyncYet;
  String get waitingForApproval;
  String get ownCheckCode;
  String get newDevice;
  String get checkCodeLabel;
  String get approve;
  String get block;
  String get history;
  String get nothingYet;
  String get download;
  String get copy;
  String get saving;
  String get waitingToSend;

  // --- Empfänger ---
  String get chooseRecipient;
  String get everyone;
  String get sendAsZip;
  String sendAsZipHint(int files);
  String get noOtherDevices;
  String get reachableDirect;
}

mixin _StartDe on Strings {
  @override
  String get sendFile => 'Datei senden';
  @override
  String get sendClipboard => 'Zwischenablage senden';
  @override
  String get syncNow => 'Jetzt abrufen';
  @override
  String get devices => 'Geräte';
  @override
  String get settings => 'Einstellungen';
  @override
  String get setTheme => 'Design';
  @override
  String themeName(ThemeChoice choice) => switch (choice) {
    ThemeChoice.system => 'Wie das System',
    ThemeChoice.light => 'Hell',
    ThemeChoice.dark => 'Dunkel',
  };
  @override
  String get licenses => 'Open-Source-Lizenzen';
  @override
  String lastSync(String time, SyncStop stop) => switch (stop) {
    SyncStop.done => 'Letzter Abruf $time: in Ordnung',
    SyncStop.network => 'Letzter Abruf $time: Server nicht erreichbar',
    SyncStop.auth => 'Letzter Abruf $time: Benutzer oder App-Passwort falsch',
    SyncStop.server => 'Letzter Abruf $time: Störung beim Server',
    SyncStop.notSetUp || SyncStop.roundLimit => 'Letzter Abruf $time: abgebrochen (${stop.name})',
  };
  @override
  String get noSyncYet => 'Noch kein Abruf';
  @override
  String get waitingForApproval =>
      'Dieses Gerät ist noch nicht zugelassen.  Auf einem vorhandenen Gerät „Zulassen" tippen '
      'und dort diesen Prüfcode vergleichen:';
  @override
  String get ownCheckCode => 'Prüfcode dieses Geräts';
  @override
  String get newDevice => 'Neues Gerät möchte beitreten';
  @override
  String get checkCodeLabel => 'Prüfcode';
  @override
  String get approve => 'Zulassen';
  @override
  String get block => 'Sperren';
  @override
  String get history => 'Verlauf';
  @override
  String get nothingYet => 'Noch nichts gesendet oder empfangen.';
  @override
  String get download => 'Herunterladen';
  @override
  String get copy => 'Kopieren';
  @override
  String get saving => 'Wird gespeichert';
  @override
  String get waitingToSend => 'Wird gleich gesendet';
  @override
  String get chooseRecipient => 'Senden an';
  @override
  String get everyone => 'Alle';
  @override
  String get sendAsZip => 'Als ZIP senden';
  @override
  String sendAsZipHint(int files) => '$files Dateien in einer ZIP-Datei';
  @override
  String get noOtherDevices => 'Noch kein anderes Gerät in der Gruppe.';
  @override
  String get reachableDirect => 'direkt erreichbar';
}

mixin _StartEn on Strings {
  @override
  String get sendFile => 'Send file';
  @override
  String get sendClipboard => 'Send clipboard';
  @override
  String get syncNow => 'Fetch now';
  @override
  String get devices => 'Devices';
  @override
  String get settings => 'Settings';
  @override
  String get setTheme => 'Theme';
  @override
  String themeName(ThemeChoice choice) => switch (choice) {
    ThemeChoice.system => 'Same as system',
    ThemeChoice.light => 'Light',
    ThemeChoice.dark => 'Dark',
  };
  @override
  String get licenses => 'Open-source licences';
  @override
  String lastSync(String time, SyncStop stop) => switch (stop) {
    SyncStop.done => 'Last fetch $time: fine',
    SyncStop.network => 'Last fetch $time: server not reachable',
    SyncStop.auth => 'Last fetch $time: user or app password wrong',
    SyncStop.server => 'Last fetch $time: server trouble',
    SyncStop.notSetUp || SyncStop.roundLimit => 'Last fetch $time: stopped (${stop.name})',
  };
  @override
  String get noSyncYet => 'No fetch yet';
  @override
  String get waitingForApproval =>
      'This device is not approved yet.  Tap "Approve" on an existing device and compare this '
      'check code there:';
  @override
  String get ownCheckCode => 'Check code of this device';
  @override
  String get newDevice => 'New device wants to join';
  @override
  String get checkCodeLabel => 'Check code';
  @override
  String get approve => 'Approve';
  @override
  String get block => 'Block';
  @override
  String get history => 'History';
  @override
  String get nothingYet => 'Nothing sent or received yet.';
  @override
  String get download => 'Download';
  @override
  String get copy => 'Copy';
  @override
  String get saving => 'Saving';
  @override
  String get waitingToSend => 'About to be sent';
  @override
  String get chooseRecipient => 'Send to';
  @override
  String get everyone => 'Everyone';
  @override
  String get sendAsZip => 'Send as ZIP';
  @override
  String sendAsZipHint(int files) => '$files files in one ZIP file';
  @override
  String get noOtherDevices => 'No other device in the group yet.';
  @override
  String get reachableDirect => 'directly reachable';
}
