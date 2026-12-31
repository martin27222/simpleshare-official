// WHAT: Texte: Einrichtung – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Setup {
  // --- Einrichtung ---
  String get setupTitle;
  String get setupIntro;
  String get setupChoose;
  String get setupLocal;
  String get setupLocalHint;
  String get setupWithServer;
  String get setupWithServerHint;
  String get setupLocalStart;
  String get davUrl;
  String get davUser;
  String get davPassword;
  String get davPasswordHint;
  String get deviceNameLabel;
  String get createGroup;
  String get joinGroup;
  String get fieldRequired;
  String get urlInvalid;
  String get codeTitle;
  String get codeExplain;
  String get codeNoted;
  String get joinCodeLabel;
  String get joinCodeHint;
  String get checkCode;
  String get joinConfirmTitle;
  String get joinConfirmExplain;
  String get joinConfirm;
  String get joinNoDevices;
  String get errGroupExists;
  String get errNoGroup;
  String errCodeForm(int words, int expected, List<int> unknown);
  String get errWrongCode;
  String get errGroupUnreadable;
  String get errAuth;
  String get errNetwork;
  String startFailed(String code);
}

mixin _SetupDe on Strings {
  @override
  String get setupTitle => 'Einrichten';
  @override
  String get setupIntro =>
      'Zugang zum eigenen WebDAV-Speicher (Fastmail: App-Passwort nur für „Files (WebDAV)", '
      'eines je Gerät).';
  @override
  String get setupChoose => 'Wie soll SimpleShare teilen?';
  @override
  String get setupLocal => 'Nur mit Freunden in der Nähe';
  @override
  String get setupLocalHint => 'Ohne Konto.  Geteilt wird im selben WLAN oder Hotspot.';
  @override
  String get setupWithServer => 'Zwischen eigenen Geräten';
  @override
  String get setupWithServerHint =>
      'Mit eigenem WebDAV-Speicher, z. B. Fastmail.  Klappt auch, wenn ein Gerät gerade aus ist.';
  @override
  String get setupLocalStart => 'Los geht’s';
  @override
  String get davUrl => 'WebDAV-Adresse';
  @override
  String get davUser => 'Benutzer';
  @override
  String get davPassword => 'App-Passwort';
  @override
  String get davPasswordHint => 'Wird nur auf diesem Gerät gespeichert, verschlüsselt.';
  @override
  String get deviceNameLabel => 'Name dieses Geräts';
  @override
  String get createGroup => 'Neue Gruppe anlegen';
  @override
  String get joinGroup => 'Bestehender Gruppe beitreten';
  @override
  String get fieldRequired => 'Pflichtfeld';
  @override
  String get urlInvalid => 'Keine gültige https-Adresse';
  @override
  String get codeTitle => 'Gruppen-Code';
  @override
  String get codeExplain =>
      'Diese 7 Wörter jetzt notieren.  Jedes weitere Gerät braucht sie zum Beitritt.  '
      'Der Code wird nur dieses eine Mal gezeigt.';
  @override
  String get codeNoted => 'Notiert, weiter';
  @override
  String get joinCodeLabel => 'Gruppen-Code (7 Wörter)';
  @override
  String get joinCodeHint => 'Wörter mit Leerzeichen getrennt';
  @override
  String get checkCode => 'Code prüfen';
  @override
  String get joinConfirmTitle => 'Geräte dieser Gruppe';
  @override
  String get joinConfirmExplain =>
      'Sind das die eigenen Geräte?  Nur dann beitreten.  Danach muss ein vorhandenes Gerät '
      'dieses Gerät zulassen.';
  @override
  String get joinConfirm => 'Stimmt, beitreten';
  @override
  String get joinNoDevices => 'Keine Geräte gefunden.';
  @override
  String get errGroupExists =>
      'Auf diesem Konto gibt es schon eine Gruppe.  Stattdessen beitreten.';
  @override
  String get errNoGroup => 'Auf diesem Konto gibt es noch keine Gruppe.  Zuerst eine anlegen.';
  @override
  String errCodeForm(int words, int expected, List<int> unknown) => unknown.isEmpty
      ? 'Der Code hat $words statt $expected Wörter.'
      : 'Unbekanntes Wort an Stelle ${unknown.map((int i) => i + 1).join(', ')}.';
  @override
  String get errWrongCode => 'Der Code passt nicht zu dieser Gruppe.';
  @override
  String get errGroupUnreadable => 'Die Gruppendatei auf dem Server ist nicht lesbar.';
  @override
  String get errAuth => 'Benutzer oder App-Passwort falsch.';
  @override
  String get errNetwork => 'Server nicht erreichbar.';
  @override
  String startFailed(String code) =>
      'SimpleShare konnte nicht starten.  „Neu laden" versucht es noch einmal.  (Fehler $code)';
}

mixin _SetupEn on Strings {
  @override
  String get setupTitle => 'Set up';
  @override
  String get setupIntro =>
      'Access to a private WebDAV storage (Fastmail: app password for "Files (WebDAV)" only, '
      'one per device).';
  @override
  String get setupChoose => 'How should SimpleShare share?';
  @override
  String get setupLocal => 'Only with friends nearby';
  @override
  String get setupLocalHint => 'No account.  Sharing works on the same Wi-Fi or hotspot.';
  @override
  String get setupWithServer => 'Between my own devices';
  @override
  String get setupWithServerHint =>
      'With a private WebDAV storage, e.g. Fastmail.  Works even when a device is off.';
  @override
  String get setupLocalStart => 'Get started';
  @override
  String get davUrl => 'WebDAV address';
  @override
  String get davUser => 'User';
  @override
  String get davPassword => 'App password';
  @override
  String get davPasswordHint => 'Stored on this device only, encrypted.';
  @override
  String get deviceNameLabel => 'Name of this device';
  @override
  String get createGroup => 'Create new group';
  @override
  String get joinGroup => 'Join existing group';
  @override
  String get fieldRequired => 'Required';
  @override
  String get urlInvalid => 'Not a valid https address';
  @override
  String get codeTitle => 'Group code';
  @override
  String get codeExplain =>
      'Write down these 7 words now.  Every further device needs them to join.  '
      'The code is shown only this once.';
  @override
  String get codeNoted => 'Noted, continue';
  @override
  String get joinCodeLabel => 'Group code (7 words)';
  @override
  String get joinCodeHint => 'Words separated by spaces';
  @override
  String get checkCode => 'Check code';
  @override
  String get joinConfirmTitle => 'Devices of this group';
  @override
  String get joinConfirmExplain =>
      'Join only if these are devices of the same owner.  Afterwards an existing device has to '
      'approve this device.';
  @override
  String get joinConfirm => 'Correct, join';
  @override
  String get joinNoDevices => 'No devices found.';
  @override
  String get errGroupExists => 'This account already has a group.  Join it instead.';
  @override
  String get errNoGroup => 'This account has no group yet.  Create one first.';
  @override
  String errCodeForm(int words, int expected, List<int> unknown) => unknown.isEmpty
      ? 'The code has $words instead of $expected words.'
      : 'Unknown word at position ${unknown.map((int i) => i + 1).join(', ')}.';
  @override
  String get errWrongCode => 'The code does not match this group.';
  @override
  String get errGroupUnreadable => 'The group file on the server cannot be read.';
  @override
  String get errAuth => 'User or app password wrong.';
  @override
  String get errNetwork => 'Server not reachable.';
  @override
  String startFailed(String code) =>
      'SimpleShare could not start.  "Reload" tries again.  (Error $code)';
}
