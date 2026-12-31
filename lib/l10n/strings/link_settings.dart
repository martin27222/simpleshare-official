// WHAT: Texte: Einstellungen der Links und Speichern einer Einstellungsseite (UX S1) – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _LinkSettings {
  String get linkPublicBase;
  String get linkPublicBaseHint;
  String get linkUploadDir;
  String get linkUploadDirHint;
  String get linkTtl;
  String days(int n);
  String get linkWarn;

  /// Zustand des Speicherns einer Einstellungsseite (UX S1).
  String get settingsSave;
  String get settingsSaving;
  String get settingsSaved;
  String get linkNotSaved;
  String get foldSizes;
  String get foldDeadlines;
  String get linkOff;
  String linkProbe(LinkProbe result);
  String get linkAddressInvalid;
  String get linkDirInvalid;
}

mixin _LinkSettingsDe on Strings {
  @override
  String get linkPublicBase => 'Öffentliche Adresse';
  @override
  String get linkPublicBaseHint =>
      'https-Adresse der Website, die den Upload-Ordner zeigt, z. B. https://teilen.example.org/';
  @override
  String get linkUploadDir => 'Upload-Ordner';
  @override
  String get linkUploadDirHint => 'Ordner auf dem WebDAV-Server, den die Website zeigt';
  @override
  String get linkTtl => 'Gültigkeit neuer Links';
  @override
  String days(int n) => n == 1 ? '1 Tag' : '$n Tage';
  @override
  String get linkWarn => 'Rückfrage ab';
  @override
  String get settingsSave => 'Speichern';
  @override
  String get settingsSaving => 'Speichert …';
  @override
  String get settingsSaved => 'Gespeichert';
  @override
  String get linkNotSaved => 'Link für andere nicht gespeichert: Eingaben prüfen.';
  @override
  String get foldSizes => 'Größengrenzen: Nachfrage, Direktweg, Server, Browser';
  @override
  String get foldDeadlines => 'Fristen: Zwischenablage, Senden, Hochladen';
  @override
  String get linkOff => 'Ausschalten';
  @override
  String linkProbe(LinkProbe result) => switch (result) {
    LinkProbe.ok => 'Eingerichtet.',
    LinkProbe.uploadFailed => 'Upload-Ordner lässt sich nicht beschreiben.',
    LinkProbe.notPublic =>
      'Die öffentliche Adresse liefert die Testdatei nicht.  Website und Ordner prüfen.',
    LinkProbe.unreachable => 'Die öffentliche Adresse antwortet nicht.  Internet und Adresse prüfen, dann erneut versuchen.',
    LinkProbe.altered =>
      'Die Website liefert veränderte Dateien.  So nicht sicher nutzbar; nicht gespeichert.',
  };
  @override
  String get linkAddressInvalid => 'Nur https-Adresse ohne ?, # und Zugangsdaten.';
  @override
  String get linkDirInvalid => 'Nur Buchstaben, Ziffern, . _ - und / als Trenner.';
}

mixin _LinkSettingsEn on Strings {
  @override
  String get linkPublicBase => 'Public address';
  @override
  String get linkPublicBaseHint =>
      'https address of the website that shows the upload folder, e.g. https://share.example.org/';
  @override
  String get linkUploadDir => 'Upload folder';
  @override
  String get linkUploadDirHint => 'Folder on the WebDAV server that the website shows';
  @override
  String get linkTtl => 'Validity of new links';
  @override
  String days(int n) => n == 1 ? '1 day' : '$n days';
  @override
  String get linkWarn => 'Ask from';
  @override
  String get settingsSave => 'Save';
  @override
  String get settingsSaving => 'Saving …';
  @override
  String get settingsSaved => 'Saved';
  @override
  String get linkNotSaved => 'Link for others not saved: check the entries.';
  @override
  String get foldSizes => 'Size limits: ask, direct, server, browser';
  @override
  String get foldDeadlines => 'Deadlines: clipboard, sending, upload';
  @override
  String get linkOff => 'Turn off';
  @override
  String linkProbe(LinkProbe result) => switch (result) {
    LinkProbe.ok => 'Set up.',
    LinkProbe.uploadFailed => 'Cannot write to the upload folder.',
    LinkProbe.notPublic =>
      'The public address does not serve the test file.  Check website and folder.',
    LinkProbe.unreachable =>
      'The public address does not answer.  Check internet and address, then try again.',
    LinkProbe.altered => 'The website serves altered files.  Not safe to use like this; not saved.',
  };
  @override
  String get linkAddressInvalid => 'Only an https address without ?, # or credentials.';
  @override
  String get linkDirInvalid => 'Only letters, digits, . _ - and / as separator.';
}
