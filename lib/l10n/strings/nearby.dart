// WHAT: Texte: Mit Person in der Nähe teilen (Browser, PLAN D42) – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Nearby {
  // --- Mit Person in der Nähe teilen (Browser, D42) ---
  String get browserReceive;
  String get browserSend;
  String get browserSendHint;
  String get browserStarting;
  String get browserScanWifi;
  String get browserCopyLink;
  String get browserShareLink;
  String get browserUseHotspot;
  String get browserStep1;
  String browserWifi(String ssid, String passphrase);
  String get browserNoInternet;
  String get browserStep2;
  String get browserWaiting;
  String get browserInfoTitle;
  String get browserInfo;
  String browserAsking(String? sender, int files, int bytes, bool text);
  String get browserUnconfirmed;
  String get browserDecline;
  String get browserAccept;
  String browserReceived(int files, String? sender);
  String get browserDelivered;
  String get browserDeclined;
  String get browserIdle;
  String browserFailure(ExchangeFailure reason);
  String get browserOpenWifi;
  String get browserRetry;
  String get browserDone;
  String get browserCopy;
}

mixin _NearbyDe on Strings {
  @override
  String get browserReceive => 'Mit Person in der Nähe teilen';
  @override
  String get browserSend => 'Person in der Nähe';
  @override
  String get browserSendHint => 'Im selben WLAN oder per Hotspot, ohne App';
  @override
  String get browserStarting => 'Wird geöffnet …';
  @override
  String get browserScanWifi => 'Mit der Kamera scannen.  Beide im selben WLAN.';
  @override
  String get browserCopyLink => 'Link kopieren';
  @override
  String get browserShareLink => 'Link teilen';
  @override
  String get browserUseHotspot => 'Nicht im selben WLAN? Hotspot öffnen';
  @override
  String get browserStep1 => '1. Mit diesem WLAN verbinden';
  @override
  String browserWifi(String ssid, String passphrase) => 'Netz: $ssid\nPasswort: $passphrase';
  @override
  String get browserNoInternet => 'Meldet das Handy „Kein Internet“: „Verbunden bleiben“ wählen.';
  @override
  String get browserStep2 => '2. Mit der Kamera scannen';
  @override
  String get browserWaiting => 'Wartet auf die andere Person …';
  @override
  String get browserInfoTitle => 'Hinweise';
  @override
  String get browserInfo =>
      'Im WLAN gegen Mitlesen geschützt: der Inhalt ist verschlüsselt, der Schlüssel steht nur im '
      'Link.  Vertrauliches oder Wichtiges besser über den Hotspot: wer das WLAN kontrolliert, '
      'könnte sonst die Seite austauschen.\n\n'
      'Klappt es nicht?\n'
      '• Gäste-WLAN oder Netz mit getrennten Geräten: Hotspot öffnen.\n'
      '• VPN mit „Verbindungen ohne VPN blockieren“ (auf einem der Geräte) sperrt das lokale Netz.\n'
      '• Link im Messenger geöffnet: im Browser öffnen.\n'
      '• Der Link gilt nur, solange dieser Bildschirm offen ist.  Wer ihn hat, kann die Seite '
      'öffnen – nur an Personen in der Nähe geben.';
  @override
  String browserAsking(String? sender, int files, int bytes, bool text) {
    final String who = sender == null ? 'Ein Gerät ohne App' : '„$sender“';
    final List<String> what = <String>[
      if (files > 0) '$files ${files == 1 ? 'Datei' : 'Dateien'} (${this.bytes(bytes)})',
      if (text) 'einen Text',
    ];
    return '$who möchte ${what.join(' und ')} senden.';
  }

  @override
  String get browserUnconfirmed => 'Ohne App, Absender unbestätigt';
  @override
  String get browserDecline => 'Ablehnen';
  @override
  String get browserAccept => 'Annehmen';
  @override
  String browserReceived(int files, String? sender) {
    final String from = sender == null ? '' : ' von „$sender“ (unbestätigt)';
    return files == 0
        ? 'Empfangen$from.'
        : '$files ${files == 1 ? 'Datei' : 'Dateien'} gespeichert$from.';
  }

  @override
  String get browserDelivered => 'Alles heruntergeladen.';
  @override
  String get browserDeclined => 'Abgelehnt.';
  @override
  String get browserIdle => 'Beendet: ${config.browserIdle.inMinutes} Minuten keine Verbindung.';
  @override
  String browserFailure(ExchangeFailure reason) => switch (reason) {
    ExchangeFailure.unsupported => 'Hotspot braucht Android 13 oder neuer.',
    ExchangeFailure.permissionDenied =>
      'Ohne das Recht „Geräte in der Nähe“ kann kein Hotspot öffnen.',
    ExchangeFailure.incompatibleMode => 'Dieses Gerät kann WLAN und Hotspot nicht gleichzeitig. WLAN kurz ausschalten, dann erneut versuchen.',
    ExchangeFailure.noChannel => 'Kein freier Funkkanal für den Hotspot.',
    ExchangeFailure.tetheringDisallowed => 'Hotspot ist auf diesem Gerät gesperrt.',
    ExchangeFailure.generic => 'Ließ sich nicht öffnen.',
    ExchangeFailure.noAddress => 'Hotspot offen, aber ohne Adresse.',
    ExchangeFailure.hotspotLost => 'Hotspot wurde beendet.',
    ExchangeFailure.wifiLost => 'WLAN-Verbindung weg.  Sitzung beendet.',
    ExchangeFailure.tooLarge =>
      'Zu groß für den Browser (Grenze in den Einstellungen).  Stattdessen „Link (WebDAV)“ wählen.',
    ExchangeFailure.saveFailed => 'Empfangen, aber Speichern gescheitert.',
  };
  @override
  String get browserOpenWifi => 'WLAN-Einstellungen';
  @override
  String get browserRetry => 'Erneut versuchen';
  @override
  String get browserDone => 'Fertig';
  @override
  String get browserCopy => 'Text kopieren';
}

mixin _NearbyEn on Strings {
  @override
  String get browserReceive => 'Share with someone nearby';
  @override
  String get browserSend => 'Someone nearby';
  @override
  String get browserSendHint => 'Same Wi-Fi or via hotspot, no app';
  @override
  String get browserStarting => 'Opening …';
  @override
  String get browserScanWifi => 'Scan with the camera.  Both on the same Wi-Fi.';
  @override
  String get browserCopyLink => 'Copy link';
  @override
  String get browserShareLink => 'Share link';
  @override
  String get browserUseHotspot => 'Not on the same Wi-Fi? Open hotspot';
  @override
  String get browserStep1 => '1. Join this Wi-Fi';
  @override
  String browserWifi(String ssid, String passphrase) => 'Network: $ssid\nPassword: $passphrase';
  @override
  String get browserNoInternet => 'If the phone reports "No internet": choose "Stay connected".';
  @override
  String get browserStep2 => '2. Scan with the camera';
  @override
  String get browserWaiting => 'Waiting for the other person …';
  @override
  String get browserInfoTitle => 'Notes';
  @override
  String get browserInfo =>
      'On Wi-Fi protected against eavesdropping: the content is encrypted, the key is only in the '
      'link.  For confidential or important things better use the hotspot: whoever controls the '
      'Wi-Fi could otherwise replace the page.\n\n'
      'Not working?\n'
      '• Guest Wi-Fi or network with isolated devices: open the hotspot.\n'
      '• A VPN with "Block connections without VPN" (on either device) blocks the local network.\n'
      '• Link opened in a messenger: open it in a browser.\n'
      '• The link only works while this screen is open.  Anyone who has it can open the page – '
      'only give it to people nearby.';
  @override
  String browserAsking(String? sender, int files, int bytes, bool text) {
    final String who = sender == null ? 'A device without the app' : '"$sender"';
    final List<String> what = <String>[
      if (files > 0) '$files ${files == 1 ? 'file' : 'files'} (${this.bytes(bytes)})',
      if (text) 'a text',
    ];
    return '$who wants to send ${what.join(' and ')}.';
  }

  @override
  String get browserUnconfirmed => 'Without app, sender unconfirmed';
  @override
  String get browserDecline => 'Decline';
  @override
  String get browserAccept => 'Accept';
  @override
  String browserReceived(int files, String? sender) {
    final String from = sender == null ? '' : ' from "$sender" (unconfirmed)';
    return files == 0 ? 'Received$from.' : '$files ${files == 1 ? 'file' : 'files'} saved$from.';
  }

  @override
  String get browserDelivered => 'Everything downloaded.';
  @override
  String get browserDeclined => 'Declined.';
  @override
  String get browserIdle => 'Ended: no connection for ${config.browserIdle.inMinutes} minutes.';
  @override
  String browserFailure(ExchangeFailure reason) => switch (reason) {
    ExchangeFailure.unsupported => 'Hotspot needs Android 13 or newer.',
    ExchangeFailure.permissionDenied =>
      'Without the "Nearby devices" permission no hotspot can open.',
    ExchangeFailure.incompatibleMode =>
      'This device cannot run Wi-Fi and hotspot at once. Turn Wi-Fi off briefly, then try again.',
    ExchangeFailure.noChannel => 'No free radio channel for the hotspot.',
    ExchangeFailure.tetheringDisallowed => 'Hotspot is blocked on this device.',
    ExchangeFailure.generic => 'Could not be opened.',
    ExchangeFailure.noAddress => 'Hotspot open, but without an address.',
    ExchangeFailure.hotspotLost => 'Hotspot was closed.',
    ExchangeFailure.wifiLost => 'Wi-Fi connection lost.  Session ended.',
    ExchangeFailure.tooLarge =>
      'Too large for the browser (limit in settings).  Choose "Link (WebDAV)" instead.',
    ExchangeFailure.saveFailed => 'Received, but saving failed.',
  };
  @override
  String get browserOpenWifi => 'Wi-Fi settings';
  @override
  String get browserRetry => 'Try again';
  @override
  String get browserDone => 'Done';
  @override
  String get browserCopy => 'Copy text';
}
