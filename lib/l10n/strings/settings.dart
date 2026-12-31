// WHAT: Texte: Einstellungen: Tailnet, Abruf, Zwischenablage, Ablage, Verlauf – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

// WHY `on _Devices`: [heldWayName] nutzt die Wegnamen von dort (gleich in beiden Sprachen).
mixin _Settings on _Devices {
  String get setBackgroundTailnet;
  String get setBackgroundTailnetHint;
  String get setBackgroundGrace;
  String get setBackgroundGraceHint;
  String shortDuration(int n);
  String get setPoll;
  String minutes(int n);
  String get setLargeAsk;
  String get setLargeAskHint;

  /// Name des Wegs, über den ein wartendes großes Element ginge (PLAN D9).
  String heldWayName(HeldWay way) => switch (way) {
    HeldWay.tailnet => tailnet,
    HeldWay.webdav => webdav,
  };
  String largeWaiting(int bytes);
  String sendVia(HeldWay way);
  String largeVia(int bytes);
  String get setCopyText;
  String get setOfferImageCopy;
  String get setClipboardTtl;
  String get setClipboardTtlHint;
  String get setSendTtl;
  String get setSendTtlHint;
  String get setUploadWait;
  String get setUploadWaitHint;
  String get setMediaPlace;
  String get setFilePlace;
  String placeName(SavePlace place);
  String get setShowHistory;
  String get setTransferDetails;
  String get setStageTimes;

  /// Warum ein Direktweg nicht geklappt hat, z. B. „Zeitüberschreitung bei Chunk 12“.
  String directFault(DirectFault fault);

  /// Name eines gemessenen Schritts; `null` = Rest (Netz, Warten auf die Gegenseite).
  String stage(TransferStage? stage);
  String version(String? version);
  String get setCheckButtons;
  String get setTextAsks;
  String get setFolder;
  String get noFolder;
  String receivePort(int? port);
  String fastCrypto({required bool active});
}

mixin _SettingsDe on Strings {
  @override
  String get setBackgroundTailnet => 'Im Hintergrund über Tailscale empfangen';
  @override
  String get setBackgroundTailnetHint =>
      'Android: zeigt eine Dauer-Benachrichtigung.  Aus = über Tailscale nur bei geöffneter App.';
  @override
  String get setBackgroundGrace => 'Nach dem Schließen weiter empfangen';
  @override
  String get setBackgroundGraceHint =>
      'So lange empfängt die App nach dem Schließen noch wie geöffnet, '
      'danach gelten die Schalter für den Hintergrund.';
  @override
  String shortDuration(int n) => switch (n) {
    < 60 => '$n s',
    < 3600 => '${n ~/ 60} min',
    < 86400 => '${n ~/ 3600} h',
    86400 => '1 Tag',
    _ => '${n ~/ 86400} Tage',
  };
  @override
  String get setPoll => 'Abruf im Hintergrund';
  @override
  String minutes(int n) => 'alle $n Minuten';
  @override
  String get setLargeAsk => 'Ohne WLAN nachfragen ab';
  @override
  String get setLargeAskHint => 'Gilt für Tailscale und WebDAV über Mobilfunk.  Im WLAN nie.';
  @override
  String largeWaiting(int bytes) => '${this.bytes(bytes)} – wartet auf WLAN';
  @override
  String sendVia(HeldWay way) => 'Über ${heldWayName(way)} senden';
  @override
  String largeVia(int bytes) => '${this.bytes(bytes)} über WebDAV';
  @override
  String get setCopyText => 'Empfangenen Text sofort kopieren';
  @override
  String get setOfferImageCopy => 'Zwischenablage-Bild zum Kopieren anbieten';
  @override
  String get setClipboardTtl => 'Gesendete Zwischenablage verfällt nach';
  @override
  String get setClipboardTtlHint =>
      'Zwischenablage an mehrere Geräte.  Zählt ab Ende des Uploads: wer sie bis dahin nicht '
      'abgeholt hat, bekommt sie nicht mehr; danach wird sie überall gelöscht.';
  @override
  String get setSendTtl => 'Dateien und gezieltes Senden verfallen nach';
  @override
  String get setSendTtlHint =>
      'Dateien und alles an genau ein Gerät.  Zählt ab Ende des Uploads: so lange können '
      'Empfänger abholen, danach wird es gelöscht.  Links für andere sind getrennt.';
  @override
  String get setUploadWait => 'Dateien warten auf den Upload höchstens';
  @override
  String get setUploadWaitHint =>
      'Zeit ab dem Teilen, bis die Datei hochgeladen ist (z. B. wartet sie auf WLAN oder Netz).  '
      'Danach gibt die App auf („Frist abgelaufen" im Verlauf).  Zwischenablage wartet nur ihre eigene Frist.';
  @override
  String get setMediaPlace => 'Bilder und Videos speichern in';
  @override
  String get setFilePlace => 'Dateien speichern in';
  @override
  String placeName(SavePlace place) => switch (place) {
    SavePlace.gallery => 'Galerie',
    SavePlace.ask => 'Immer fragen',
    SavePlace.downloads => 'Downloads',
    SavePlace.folder => 'Eigener Ordner',
  };
  @override
  String get setShowHistory => 'Verlauf auf dem Startbildschirm';
  @override
  String get setTransferDetails => 'Details zu Übertragungen (Weg, Dauer, Tempo)';
  @override
  String get setStageTimes => 'Zeitaufteilung im Verlauf (wo die Zeit bleibt)';
  @override
  String directFault(DirectFault fault) => '${_problem(fault)} bei ${_step(fault)}';

  // WHY getrennt: zwei Fallunterscheidungen in einer Funktion lägen über der Komplexitätsgrenze.
  String _problem(DirectFault fault) => switch (fault.problem) {
    DirectProblem.noAnswer => 'keine Antwort',
    DirectProblem.refused => 'Empfänger nimmt direkt nicht an',
    DirectProblem.timeout => 'Zeitüberschreitung',
    DirectProblem.connection => 'Verbindung abgebrochen',
    DirectProblem.status => 'Fehler ${fault.status}',
    DirectProblem.unreadable => 'Antwort unlesbar',
    DirectProblem.tooLarge => 'Antwort zu groß',
    DirectProblem.notPrivate => 'Adresse nicht privat',
  };

  String _step(DirectFault fault) => switch (fault.step) {
    DirectStep.hello => 'Verbindungsaufbau',
    DirectStep.manifest => 'Anmeldung des Elements',
    DirectStep.state => 'Abfrage des Stands',
    DirectStep.chunk => 'Chunk ${fault.chunk}',
    DirectStep.commit => 'Abschluss',
  };

  @override
  String stage(TransferStage? stage) => switch (stage) {
    TransferStage.prepare => 'Vorbereiten',
    TransferStage.read => 'Lesen',
    TransferStage.encrypt => 'Verschlüsseln',
    TransferStage.decrypt => 'Entschlüsseln',
    TransferStage.write => 'Schreiben',
    TransferStage.save => 'Stand speichern',
    TransferStage.verify => 'Prüfsumme',
    null => 'Netz + Gegenseite',
  };
  @override
  String version(String? version) => 'Version ${version ?? '– (Entwicklungsstand)'}';
  @override
  String get setCheckButtons => 'Geräte: Knopf „Prüfen" je Verbindung';
  @override
  String get setTextAsks => 'Bei Text den Empfänger wählen';
  @override
  String get setFolder => 'Eigener Ordner';
  @override
  String get noFolder => 'noch keiner gewählt';
  @override
  String receivePort(int? port) =>
      port == null ? 'Direkter Empfang: gerade aus' : 'Direkter Empfang: Port $port';
  @override
  String fastCrypto({required bool active}) =>
      active ? 'Verschlüsselung: schnell (System)' : 'Verschlüsselung: langsam (reines Dart)';
}

mixin _SettingsEn on Strings {
  @override
  String get setBackgroundTailnet => 'Receive in background via Tailscale';
  @override
  String get setBackgroundTailnetHint =>
      'Android: shows a permanent notification.  Off = via Tailscale only while the app is open.';
  @override
  String get setBackgroundGrace => 'Keep receiving after closing';
  @override
  String get setBackgroundGraceHint =>
      'For this long after closing, the app still receives as if open; '
      'then the background switches apply.';
  @override
  String shortDuration(int n) => switch (n) {
    < 60 => '$n s',
    < 3600 => '${n ~/ 60} min',
    < 86400 => '${n ~/ 3600} h',
    86400 => '1 day',
    _ => '${n ~/ 86400} days',
  };
  @override
  String get setPoll => 'Background fetch';
  @override
  String minutes(int n) => 'every $n minutes';
  @override
  String get setLargeAsk => 'Without Wi-Fi, ask from';
  @override
  String get setLargeAskHint =>
      'Applies to Tailscale and WebDAV over mobile data.  Never on Wi-Fi.';
  @override
  String largeWaiting(int bytes) => '${this.bytes(bytes)} – waiting for Wi-Fi';
  @override
  String sendVia(HeldWay way) => 'Send via ${heldWayName(way)}';
  @override
  String largeVia(int bytes) => '${this.bytes(bytes)} via WebDAV';
  @override
  String get setCopyText => 'Copy received text immediately';
  @override
  String get setOfferImageCopy => 'Offer clipboard image for copying';
  @override
  String get setClipboardTtl => 'Sent clipboard expires after';
  @override
  String get setClipboardTtlHint =>
      'Clipboard sent to several devices.  Counts from the end of the upload: devices that have '
      'not fetched it by then will not get it; afterwards it is deleted everywhere.';
  @override
  String get setSendTtl => 'Files and targeted sends expire after';
  @override
  String get setSendTtlHint =>
      'Files and anything sent to one device.  Counts from the end of the upload: recipients can '
      'fetch it until then, afterwards it is deleted.  Links for others are separate.';
  @override
  String get setUploadWait => 'Files wait for upload at most';
  @override
  String get setUploadWaitHint =>
      'Time from sharing until the file is uploaded (e.g. while waiting for Wi-Fi or a network).  '
      'Then the app gives up ("deadline passed" in history).  Clipboard only waits its own expiry time.';
  @override
  String get setMediaPlace => 'Save images and videos to';
  @override
  String get setFilePlace => 'Save files to';
  @override
  String placeName(SavePlace place) => switch (place) {
    SavePlace.gallery => 'Gallery',
    SavePlace.ask => 'Always ask',
    SavePlace.downloads => 'Downloads',
    SavePlace.folder => 'Own folder',
  };
  @override
  String get setShowHistory => 'History on the start screen';
  @override
  String get setTransferDetails => 'Transfer details (way, duration, speed)';
  @override
  String get setStageTimes => 'Time breakdown in history (where the time goes)';
  @override
  String directFault(DirectFault fault) => '${_problem(fault)} at ${_step(fault)}';

  // WHY getrennt: zwei Fallunterscheidungen in einer Funktion lägen über der Komplexitätsgrenze.
  String _problem(DirectFault fault) => switch (fault.problem) {
    DirectProblem.noAnswer => 'no answer',
    DirectProblem.refused => 'receiver does not accept directly',
    DirectProblem.timeout => 'timeout',
    DirectProblem.connection => 'connection lost',
    DirectProblem.status => 'error ${fault.status}',
    DirectProblem.unreadable => 'unreadable answer',
    DirectProblem.tooLarge => 'answer too large',
    DirectProblem.notPrivate => 'address not private',
  };

  String _step(DirectFault fault) => switch (fault.step) {
    DirectStep.hello => 'connecting',
    DirectStep.manifest => 'announcing the item',
    DirectStep.state => 'asking for progress',
    DirectStep.chunk => 'chunk ${fault.chunk}',
    DirectStep.commit => 'finishing',
  };

  @override
  String stage(TransferStage? stage) => switch (stage) {
    TransferStage.prepare => 'Prepare',
    TransferStage.read => 'Read',
    TransferStage.encrypt => 'Encrypt',
    TransferStage.decrypt => 'Decrypt',
    TransferStage.write => 'Write',
    TransferStage.save => 'Save state',
    TransferStage.verify => 'Checksum',
    null => 'Network + other side',
  };
  @override
  String version(String? version) => 'Version ${version ?? '– (development build)'}';
  @override
  String get setCheckButtons => 'Devices: “Check” button per connection';
  @override
  String get setTextAsks => 'Choose recipient for text';
  @override
  String get setFolder => 'Own folder';
  @override
  String get noFolder => 'none chosen yet';
  @override
  String receivePort(int? port) =>
      port == null ? 'Direct receiving: currently off' : 'Direct receiving: port $port';
  @override
  String fastCrypto({required bool active}) =>
      active ? 'Encryption: fast (system)' : 'Encryption: slow (pure Dart)';
}
