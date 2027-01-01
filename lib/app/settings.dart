// WHAT: Einstellungen des Nutzers auf diesem Gerät (PLAN D6, D9–D12, D26, D27, D31) und ihr Speicherort.
// WHY: ein unveränderliches Objekt: wer entscheidet, liest alle Werte EINMAL zusammen (Constitution: Erhebung ≠ Nutzung); geändert wird nur über `SettingsStore.save`.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simpleshare/app/platform_caps.dart';
import 'package:simpleshare/app/wifi_trust.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/store/json_file.dart';
import 'package:simpleshare/core/sync/scheduler.dart';

export 'package:simpleshare/app/platform_caps.dart';

/// Wohin empfangene Bilder/Videos bzw. Dateien gehen (PLAN D11, D31).
enum SavePlace {
  /// Nur für Bilder und Videos.
  gallery,

  /// Bei jedem Empfang fragen.
  ask,
  downloads,

  /// [AppSettings.targetFolder].
  folder,
}

/// „Im Hintergrund über WLAN empfangen" (PLAN D27).  [never] = nur bei offener App,
/// [trusted] = zusätzlich in vertrauten WLANs, [always] = in jedem WLAN und am Kabel.
enum WifiBackground { never, trusted, always }

/// Hell, dunkel oder wie das System (UX S3).
enum ThemeChoice { system, light, dark }

/// Wählbare Orte für Bilder und Videos auf [platform].
List<SavePlace> mediaPlaces(DevicePlatform platform) => <SavePlace>[
  for (final SavePlace place in SavePlace.values)
    if (place != SavePlace.gallery || hasGallery(platform)) place,
];

/// Für Dateien gibt es keine Galerie.
const List<SavePlace> filePlaces = <SavePlace>[
  SavePlace.ask,
  SavePlace.downloads,
  SavePlace.folder,
];

class AppSettings {
  const AppSettings({
    required this.directReceive,
    required this.backgroundWifi,
    required this.trustedWifis,
    required this.trustOwnHotspot,
    required this.backgroundTailnet,
    required this.backgroundGraceSeconds,
    required this.clipboardTtlSeconds,
    required this.sendTtlSeconds,
    required this.uploadWaitSeconds,
    required this.pollMinutes,
    required this.largeAskBytes,
    required this.directMaxBytes,
    required this.webdavMaxBytes,
    required this.browserSendMaxBytes,
    required this.copyTextAutomatically,
    required this.offerImageCopy,
    required this.mediaPlace,
    required this.filePlace,
    required this.textAsksRecipient,
    required this.targetFolder,
    required this.lastFolder,
    required this.showCheckButtons,
    required this.showHistory,
    required this.showTransferDetails,
    required this.showStageTimes,
    required this.theme,
    required this.linkPublicBase,
    required this.linkUploadDir,
    required this.linkTtlDays,
    required this.linkWarnBytes,
  }) : assert(mediaPlace != SavePlace.folder || targetFolder != null),
       assert(filePlace != SavePlace.folder || targetFolder != null),
       assert(filePlace != SavePlace.gallery);

  /// Voreinstellungen laut PLAN.
  factory AppSettings.defaults(DevicePlatform platform) => AppSettings(
    directReceive: true,
    // WHY WLAN aus, Tailscale an: Tailscale erkennt Geräte am Schlüssel, ein WLAN nur an
    // fälschbaren Merkmalen (Adressbereich, Name).  Im eigenen WLAN läuft Tailscale ohnehin direkt.
    backgroundWifi: WifiBackground.never,
    trustedWifis: const <TrustedWifi>[],
    // WHY aus: ob der eigene Hotspot ein Passwort hat, kann die App nicht lesen (nur System-Apps).
    trustOwnHotspot: false,
    backgroundTailnet: true,
    backgroundGraceSeconds: config.backgroundGraceDefaultSeconds,
    clipboardTtlSeconds: config.clipboardTtlDefaultSeconds,
    sendTtlSeconds: config.sendTtlDefaultSeconds,
    uploadWaitSeconds: config.uploadWaitDefaultSeconds,
    // WHY Aus (Nutzer, 2026-12-05): abgerufen wird beim Öffnen, Profilstart, Aufwachen und per
    // Knopf; ein Takt im Hintergrund kostet nur Fastmail-Kontingent (Abrufe/Tag, PLAN R1).
    pollMinutes: null,
    largeAskBytes: config.largeAskBytesDefault,
    directMaxBytes: config.directMaxBytesDefault,
    webdavMaxBytes: config.webdavMaxBytesDefault,
    browserSendMaxBytes: config.browserSendMaxBytesDefault,
    copyTextAutomatically: true,
    offerImageCopy: hasImageClipboard(platform),
    mediaPlace: SavePlace.downloads,
    filePlace: SavePlace.downloads,
    textAsksRecipient: false,
    targetFolder: null,
    lastFolder: null,
    showCheckButtons: true,
    showHistory: true,
    // WHY aus: Tempo und Dauer sind Statistik, standardmäßig aus (UX S4).
    showTransferDetails: false,
    showStageTimes: false,
    theme: ThemeChoice.system,
    linkPublicBase: null,
    linkUploadDir: config.linkDefaultUploadDir,
    linkTtlDays: config.linkTtlDefaultDays,
    linkWarnBytes: config.linkWarnBytesDefault,
  );

  factory AppSettings.fromJson(Map<String, Object?> json, DevicePlatform platform) {
    final int? pollMinutes = readOptional<int>(json, 'pollMinutes');
    if (pollMinutes != null && !pollMinuteChoices(platform).contains(pollMinutes)) {
      throw const FormatException('Feld "pollMinutes": kein wählbares Intervall');
    }
    final String? targetFolder = readOptional<String>(json, 'targetFolder');
    final AppSettings defaults = AppSettings.defaults(platform);
    // WHY Übernahme: Dateien bis v0.1.14 kennen nur „Galerie ja/nein" + Zielordner.
    final bool legacy = !json.containsKey('mediaPlace');
    final SavePlace oldPlace = targetFolder == null ? SavePlace.downloads : SavePlace.folder;
    final SavePlace mediaPlace;
    if (!legacy) {
      mediaPlace = readEnum(json, 'mediaPlace', mediaPlaces(platform));
    } else if (readField<bool>(json, 'imagesToGallery') && hasGallery(platform)) {
      mediaPlace = SavePlace.gallery;
    } else {
      mediaPlace = oldPlace;
    }
    final SavePlace filePlace = legacy ? oldPlace : readEnum(json, 'filePlace', filePlaces);
    final bool needsFolder = mediaPlace == SavePlace.folder || filePlace == SavePlace.folder;
    if (needsFolder && targetFolder == null) {
      throw const FormatException('Eigener Ordner gewählt, aber keiner gespeichert');
    }
    // WHY Übernahme: ältere Dateien kennen nur „Im Hintergrund empfangen" (Standard aus, auf
    // keinem Gerät bewusst gewählt) → dort gelten die neuen Voreinstellungen.
    final bool legacyBackground = !json.containsKey('backgroundTailnet');
    return AppSettings(
      directReceive: readField<bool>(json, 'directReceive'),
      backgroundWifi: _readWifiBackground(json, legacy: legacyBackground, defaults: defaults),
      trustedWifis: switch (readOptional<List<Object?>>(json, 'trustedWifis')) {
        null => defaults.trustedWifis,
        final List<Object?> list => _readTrustedWifis(list),
      },
      trustOwnHotspot: readOptional<bool>(json, 'trustOwnHotspot') ?? defaults.trustOwnHotspot,
      backgroundTailnet: legacyBackground
          ? defaults.backgroundTailnet
          : readField<bool>(json, 'backgroundTailnet'),
      backgroundGraceSeconds: _checkChoice(
        readOptional<int>(json, 'backgroundGraceSeconds') ?? defaults.backgroundGraceSeconds,
        config.backgroundGraceChoices,
        'backgroundGraceSeconds',
      ),
      clipboardTtlSeconds: _checkChoice(
        readOptional<int>(json, 'clipboardTtlSeconds') ?? defaults.clipboardTtlSeconds,
        config.clipboardTtlChoices,
        'clipboardTtlSeconds',
      ),
      sendTtlSeconds: _checkChoice(
        readOptional<int>(json, 'sendTtlSeconds') ?? defaults.sendTtlSeconds,
        config.sendTtlChoices,
        'sendTtlSeconds',
      ),
      uploadWaitSeconds: _checkChoice(
        readOptional<int>(json, 'uploadWaitSeconds') ?? defaults.uploadWaitSeconds,
        config.uploadWaitChoices,
        'uploadWaitSeconds',
      ),
      pollMinutes: pollMinutes,
      copyTextAutomatically: readField<bool>(json, 'copyTextAutomatically'),
      offerImageCopy: offerImageCopyOn(readField<bool>(json, 'offerImageCopy'), platform),
      mediaPlace: mediaPlace,
      filePlace: filePlace,
      textAsksRecipient: readField<bool>(json, 'textAsksRecipient'),
      targetFolder: targetFolder,
      // WHY optional ab hier: Felder kamen später dazu; ältere Dateien kennen sie nicht →
      // Voreinstellung.
      lastFolder: readOptional<String>(json, 'lastFolder'),
      showCheckButtons: readOptional<bool>(json, 'showCheckButtons') ?? defaults.showCheckButtons,
      showHistory: readOptional<bool>(json, 'showHistory') ?? defaults.showHistory,
      showTransferDetails:
          readOptional<bool>(json, 'showTransferDetails') ?? defaults.showTransferDetails,
      showStageTimes: readOptional<bool>(json, 'showStageTimes') ?? defaults.showStageTimes,
      theme: json.containsKey('theme')
          ? readEnum(json, 'theme', ThemeChoice.values)
          : defaults.theme,
      linkPublicBase: switch (readOptional<String>(json, 'linkPublicBase')) {
        null => null,
        final String base => parsePublicBase(base).toString(),
      },
      linkUploadDir: checkLinkUploadDir(
        readOptional<String>(json, 'linkUploadDir') ?? defaults.linkUploadDir,
      ),
      linkTtlDays: _checkChoice(
        readOptional<int>(json, 'linkTtlDays') ?? defaults.linkTtlDays,
        config.linkTtlDays,
        'linkTtlDays',
      ),
      // WHY ohne Übernahme von `largeOnlyOnWifi` (bis v0.1.x): die neue Regel fragt statt zu
      // sperren; die Voreinstellung passt für beide alten Werte.
      largeAskBytes: _checkChoice(
        readOptional<int>(json, 'largeAskBytes') ?? defaults.largeAskBytes,
        config.largeAskBytesChoices,
        'largeAskBytes',
      ),
      directMaxBytes: _checkChoice(
        readOptional<int>(json, 'directMaxBytes') ?? defaults.directMaxBytes,
        config.directMaxBytesChoices,
        'directMaxBytes',
      ),
      webdavMaxBytes: _checkChoice(
        readOptional<int>(json, 'webdavMaxBytes') ?? defaults.webdavMaxBytes,
        config.webdavMaxBytesChoices,
        'webdavMaxBytes',
      ),
      browserSendMaxBytes: _checkChoice(
        readOptional<int>(json, 'browserSendMaxBytes') ?? defaults.browserSendMaxBytes,
        config.browserSendMaxBytesChoices,
        'browserSendMaxBytes',
      ),
      linkWarnBytes: _checkChoice(
        readOptional<int>(json, 'linkWarnBytes') ?? defaults.linkWarnBytes,
        config.linkWarnBytesChoices,
        'linkWarnBytes',
      ),
    );
  }

  /// Direktempfang überhaupt erlaubt (PLAN D26 „abschaltbar").
  final bool directReceive;

  /// „Im Hintergrund über WLAN empfangen" (PLAN D27): wann der Port an WLAN-/Kabel-/Hotspot-Adressen
  /// auch offen ist, solange die App nicht geöffnet ist.  Bei geöffneter App ist er immer offen.
  /// WHY Schlüssel `wifiBackground` in der Datei: `backgroundWifi` ist dort der alte Schalter
  /// (an/aus), den ältere App-Versionen weiter lesen.
  final WifiBackground backgroundWifi;

  /// Vertraute WLANs für [WifiBackground.trusted].  Nur lokal, nie in der Gruppe geteilt.
  /// WHY lokal: WLAN-Namen verraten Orte (Datensparsamkeit); jedes Profil trägt selbst ein.
  final List<TrustedWifi> trustedWifis;

  /// Eigener WLAN-Hotspot (PLAN D39, nur Android) zählt bei [WifiBackground.trusted] als vertraut.
  final bool trustOwnHotspot;

  /// „Im Hintergrund über Tailscale empfangen" (PLAN D27): Port an der Tailscale-Adresse auch offen,
  /// solange die App nicht geöffnet ist.
  final bool backgroundTailnet;

  /// So viele Sekunden nach dem Schließen empfängt die App noch wie geöffnet (PLAN D27).
  final int backgroundGraceSeconds;

  /// So lange gilt ein gesendetes Zwischenablage-Element (D29); danach verfällt es überall.
  final int clipboardTtlSeconds;

  /// Frist für Dateien und gezielt gesendete Zwischenablage (an genau ein Gerät).
  final int sendTtlSeconds;

  /// So lange darf eine Datei auf ihren Upload warten (WLAN, offline, Direktweg).
  final int uploadWaitSeconds;

  /// Abruf-Intervall im Hintergrund in Minuten (PLAN D10).  `null` = Aus.
  final int? pollMinutes;

  /// Ohne WLAN ab dieser Größe erst nach Rückfrage senden bzw. laden (PLAN D9).
  final int largeAskBytes;

  /// Höchstgröße je Datei: insgesamt (Direktweg) und über WebDAV (PLAN D8).
  final int directMaxBytes;
  final int webdavMaxBytes;

  /// Höchstgröße je Datei an einen Browser (PLAN D42): der Browser entschlüsselt im Speicher.
  final int browserSendMaxBytes;

  /// Empfangenen Text sofort in die Zwischenablage legen (PLAN D12).  Aus = nur anbieten.
  final bool copyTextAutomatically;

  /// Empfangenes Zwischenablage-Bild mit „Kopieren" anbieten (PLAN D12).  Aus = wie ein Bild speichern.
  final bool offerImageCopy;

  /// Wohin Bilder und Videos gehen (PLAN D31).
  final SavePlace mediaPlace;

  /// Wohin alle anderen Dateien gehen; nie [SavePlace.gallery].
  final SavePlace filePlace;

  /// Text nicht sofort an alle senden, sondern die Empfängerliste zeigen (PLAN D6).
  final bool textAsksRecipient;

  /// Eigener Zielordner (Kennung der Plattform) für [SavePlace.folder].  `null` = keiner gewählt.
  final String? targetFolder;

  /// Zuletzt gewählter eigener Ordner (Einstellung oder Abfrage beim Empfang).  Erscheint in der
  /// Abfrage als eigene Wahl und ist Startordner der Ordnerauswahl.  `null` = nie gewählt.
  final String? lastFolder;

  /// Geräte: Knopf „Prüfen" hinter jeder Zeile (WLAN, Tailnet, WebDAV).  Oben rechts gibt es
  /// immer einen Knopf für alle.
  final bool showCheckButtons;

  /// Startbildschirm: Verlauf zeigen.
  final bool showHistory;

  /// Übertragungen: Weg, Dauer und Tempo zeigen (Balken und Status immer).
  final bool showTransferDetails;

  /// Verlauf: wofür die Zeit einer Übertragung draufging (Fehlersuche beim Tempo).
  /// WHY aus als Voreinstellung: lange Zeilen, nur bei Bedarf nützlich; gemessen wird immer.
  final bool showStageTimes;

  /// Design der Oberfläche; Voreinstellung wie das System (UX S3).
  final ThemeChoice theme;

  /// Öffentliche Adresse der Website für „Link für andere" (PLAN_PUBLIC_LINKS L1).
  /// `null` = nicht eingerichtet.  Immer `https://…/`.
  final String? linkPublicBase;

  /// Ordner unter dem WebDAV-Konto, den die Website zeigt (L1).
  /// WHY relativ zum Konto: die Zugangsdaten gehen so nie an einen anderen Server.
  final String linkUploadDir;

  /// Gültigkeit neuer Links in Tagen (L7).
  final int linkTtlDays;

  /// Ab dieser Größe warnt die App vor dem Hochladen (L10).
  final int linkWarnBytes;

  /// WHY Funktionen statt `null` = „unverändert": [pollMinutes] und [targetFolder] dürfen selbst
  /// `null` sein.
  AppSettings copyWith({
    bool? directReceive,
    WifiBackground? backgroundWifi,
    List<TrustedWifi>? trustedWifis,
    bool? trustOwnHotspot,
    bool? backgroundTailnet,
    int? backgroundGraceSeconds,
    int? clipboardTtlSeconds,
    int? sendTtlSeconds,
    int? uploadWaitSeconds,
    int? Function()? pollMinutes,
    int? largeAskBytes,
    int? directMaxBytes,
    int? webdavMaxBytes,
    int? browserSendMaxBytes,
    bool? copyTextAutomatically,
    bool? offerImageCopy,
    SavePlace? mediaPlace,
    SavePlace? filePlace,
    bool? textAsksRecipient,
    String? Function()? targetFolder,
    String? Function()? lastFolder,
    bool? showCheckButtons,
    bool? showHistory,
    bool? showTransferDetails,
    bool? showStageTimes,
    ThemeChoice? theme,
    String? Function()? linkPublicBase,
    String? linkUploadDir,
    int? linkTtlDays,
    int? linkWarnBytes,
  }) => AppSettings(
    directReceive: directReceive ?? this.directReceive,
    backgroundWifi: backgroundWifi ?? this.backgroundWifi,
    trustedWifis: trustedWifis ?? this.trustedWifis,
    trustOwnHotspot: trustOwnHotspot ?? this.trustOwnHotspot,
    backgroundTailnet: backgroundTailnet ?? this.backgroundTailnet,
    backgroundGraceSeconds: backgroundGraceSeconds ?? this.backgroundGraceSeconds,
    clipboardTtlSeconds: clipboardTtlSeconds ?? this.clipboardTtlSeconds,
    sendTtlSeconds: sendTtlSeconds ?? this.sendTtlSeconds,
    uploadWaitSeconds: uploadWaitSeconds ?? this.uploadWaitSeconds,
    pollMinutes: pollMinutes == null ? this.pollMinutes : pollMinutes(),
    largeAskBytes: largeAskBytes ?? this.largeAskBytes,
    directMaxBytes: directMaxBytes ?? this.directMaxBytes,
    webdavMaxBytes: webdavMaxBytes ?? this.webdavMaxBytes,
    browserSendMaxBytes: browserSendMaxBytes ?? this.browserSendMaxBytes,
    copyTextAutomatically: copyTextAutomatically ?? this.copyTextAutomatically,
    offerImageCopy: offerImageCopy ?? this.offerImageCopy,
    mediaPlace: mediaPlace ?? this.mediaPlace,
    filePlace: filePlace ?? this.filePlace,
    textAsksRecipient: textAsksRecipient ?? this.textAsksRecipient,
    targetFolder: targetFolder == null ? this.targetFolder : targetFolder(),
    lastFolder: lastFolder == null ? this.lastFolder : lastFolder(),
    showCheckButtons: showCheckButtons ?? this.showCheckButtons,
    showHistory: showHistory ?? this.showHistory,
    showTransferDetails: showTransferDetails ?? this.showTransferDetails,
    showStageTimes: showStageTimes ?? this.showStageTimes,
    theme: theme ?? this.theme,
    linkPublicBase: linkPublicBase == null ? this.linkPublicBase : linkPublicBase(),
    linkUploadDir: linkUploadDir ?? this.linkUploadDir,
    linkTtlDays: linkTtlDays ?? this.linkTtlDays,
    linkWarnBytes: linkWarnBytes ?? this.linkWarnBytes,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'directReceive': directReceive,
    'wifiBackground': backgroundWifi.name,
    // WHY zusätzlich der alte Schalter: eine ältere App-Version liest sonst die Datei nicht mehr
    // (Pflichtfeld).  „In vertrauten WLANs" wird dort zu aus (sichere Seite).
    'backgroundWifi': backgroundWifi == WifiBackground.always,
    'trustedWifis': trustedWifis.map((TrustedWifi t) => t.toJson()).toList(),
    'trustOwnHotspot': trustOwnHotspot,
    'backgroundTailnet': backgroundTailnet,
    'backgroundGraceSeconds': backgroundGraceSeconds,
    'clipboardTtlSeconds': clipboardTtlSeconds,
    'sendTtlSeconds': sendTtlSeconds,
    'uploadWaitSeconds': uploadWaitSeconds,
    'pollMinutes': pollMinutes,
    'largeAskBytes': largeAskBytes,
    'directMaxBytes': directMaxBytes,
    'webdavMaxBytes': webdavMaxBytes,
    'browserSendMaxBytes': browserSendMaxBytes,
    'copyTextAutomatically': copyTextAutomatically,
    'offerImageCopy': offerImageCopy,
    'mediaPlace': mediaPlace.name,
    'filePlace': filePlace.name,
    'textAsksRecipient': textAsksRecipient,
    'targetFolder': targetFolder,
    'lastFolder': lastFolder,
    'showCheckButtons': showCheckButtons,
    'showHistory': showHistory,
    'showTransferDetails': showTransferDetails,
    'showStageTimes': showStageTimes,
    'theme': theme.name,
    'linkPublicBase': linkPublicBase,
    'linkUploadDir': linkUploadDir,
    'linkTtlDays': linkTtlDays,
    'linkWarnBytes': linkWarnBytes,
  };
}

/// Bis v0.1.x: Schalter `backgroundWifi` (an/aus) → aus = [WifiBackground.never], an = [always].
WifiBackground _readWifiBackground(
  Map<String, Object?> json, {
  required bool legacy,
  required AppSettings defaults,
}) {
  if (json.containsKey('wifiBackground')) {
    return readEnum(json, 'wifiBackground', WifiBackground.values);
  }
  if (legacy) {
    return defaults.backgroundWifi;
  }
  return readField<bool>(json, 'backgroundWifi') ? WifiBackground.always : WifiBackground.never;
}

List<TrustedWifi> _readTrustedWifis(List<Object?> list) {
  if (list.length > config.trustedWifiMax) {
    throw const FormatException('Feld "trustedWifis": zu viele Einträge');
  }
  final List<TrustedWifi> parsed = list
      .map(
        (Object? e) => e is Map<String, Object?>
            ? TrustedWifi.fromJson(e)
            : throw const FormatException('Feld "trustedWifis": kein Eintrag'),
      )
      .toList();
  // WHY werfen: die App schreibt nie Doppelte; eine solche Datei kommt nicht von ihr.
  if (parsed.toSet().length != parsed.length) {
    throw const FormatException('Feld "trustedWifis": doppelter Eintrag');
  }
  return parsed;
}

int _checkChoice(int value, List<int> choices, String key) {
  if (!choices.contains(value)) {
    throw FormatException('Feld "$key": kein wählbarer Wert');
  }
  return value;
}

/// Ordnerpfad unter dem Konto: Teile aus Buchstaben, Ziffern, `-`, `_`, `.`; kein `.`/`..`;
/// weder gleich noch über noch unter dem Ordner der Gruppe.
/// WHY eng: der Pfad wird Teil von Server-Adressen; öffentlich und privat dürfen sich nie
/// mischen.
String checkLinkUploadDir(String text) {
  final List<String> parts = text.trim().split('/').where((String s) => s.isNotEmpty).toList();
  final bool ok =
      parts.isNotEmpty &&
      parts.every(
        (String s) => RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(s) && s != '.' && s != '..',
      ) &&
      !_overlapsGroupRoot(parts);
  if (!ok) {
    throw const FormatException('Ordnername ungültig');
  }
  return parts.join('/');
}

/// Einer der Pfade beginnt mit dem anderen.  WHY klein geschrieben: manche Server
/// unterscheiden Groß-/Kleinschreibung nicht.
bool _overlapsGroupRoot(List<String> parts) {
  final List<String> root = config.serverRoot.toLowerCase().split('/');
  final List<String> dir = parts.map((String s) => s.toLowerCase()).toList();
  final int common = dir.length < root.length ? dir.length : root.length;
  return Iterable<int>.generate(common).every((int i) => dir[i] == root[i]);
}

/// `settings.json` und `daily.json` im App-Datenordner.
class SettingsStore {
  SettingsStore(this.root, this.platform);

  final Directory root;
  final DevicePlatform platform;

  File get _settingsFile => File(p.join(root.path, 'settings.json'));

  File get _dailyFile => File(p.join(root.path, 'daily.json'));

  /// Fehlt die Datei, gelten die Voreinstellungen.  Eine kaputte Datei wirft (fällt auf).
  Future<AppSettings> load() async => switch (await readJsonFile(_settingsFile)) {
    null => AppSettings.defaults(platform),
    final Map<String, Object?> json => AppSettings.fromJson(json, platform),
  };

  Future<void> save(AppSettings settings) => writeJsonAtomic(_settingsFile, settings.toJson());

  /// Letzter Tagescheck (PLAN D18).  `null` = nie.
  Future<DateTime?> lastDailyCheck() async => switch (await readJsonFile(_dailyFile)) {
    null => null,
    final Map<String, Object?> json => readTime(json, 'at'),
  };

  Future<void> saveDailyCheck(DateTime at) =>
      writeJsonAtomic(_dailyFile, <String, Object?>{'at': at.millisecondsSinceEpoch});
}
