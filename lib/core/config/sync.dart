// WHAT: Fristen und Abruf des Abgleichs (PLAN D10, D18, D29, PROTOCOL §5).
// WHY: Fristen sind Entscheidungen; verstreute Zahlen ließen sich nicht prüfen.

// --- Fristen (D18, D29, PROTOCOL §5) ---
const Duration itemMaxAge = Duration(days: 7);

/// Wählbare Frist eines Zwischenablage-Elements in Sekunden (D29); steht im Manifest.
/// WHY 2 min Standard (Nutzer, 2026-12-06): genug Zeit, die App auf dem Zielgerät zu öffnen.
const List<int> clipboardTtlChoices = <int>[30, 60, 120, 300];
const int clipboardTtlDefaultSeconds = 120;

/// Wählbare Frist für Dateien und gezieltes Senden in Sekunden; steht im Manifest.
/// WHY 10 min Standard (Nutzer, 2026-12-06): WebDAV ist Zwischenablage, kein Speicher;
/// sobald alle abgeholt haben, wird ohnehin gelöscht.  Höchstens [itemMaxAge].
const List<int> sendTtlChoices = <int>[120, 600, 3600, 86400, 604800];
const int sendTtlDefaultSeconds = 600;

/// Wie lange eine Datei vor dem Upload warten darf (WLAN, offline, Direktweg); danach gibt der
/// Absender mit „Frist" auf.  WHY 1 h (Nutzer, 2026-12-06): länger Liegendes ist meist nicht
/// mehr gewollt.  Die Zwischenablage wartet nur ihre eigene Frist.
const List<int> uploadWaitChoices = <int>[600, 3600, 21600, 86400];
const int uploadWaitDefaultSeconds = 3600;

/// Längstes mögliches Warten; Empfänger kennen die Einstellung des Senders nicht.
const Duration uploadWaitMax = Duration(seconds: 86400);

/// Liegt ein Fristende schon zurück, ohne dass der Lauf das Element abschloss (Server-Uhr
/// maßgeblich), so oft erneut prüfen.  WHY: ohne Abruf-Takt liefe sonst nie wieder ein Lauf.
const Duration expiryRecheck = Duration(minutes: 1);

/// Element eines Freundes ohne „Annehmen“/„Ablehnen“ wird danach gelöscht (Plan F_freunde E10).
/// WHY: es sperrt sonst jedes weitere Element des Freundes (1 offenes) und hielte Daten ewig;
/// ein Tag reicht, um eine Abfrage vom Vortag noch zu beantworten.
const Duration friendAcceptWait = Duration(hours: 24);

/// Lokale Zwischenablage nach Empfang leeren (D29; führt die Plattform aus).
const Duration clipboardClearAfter = Duration(minutes: 5);

/// Größerer Text wird nicht in die Zwischenablage gelegt, sondern als Datei gespeichert.
/// WHY: Android reicht die Zwischenablage zwischen Prozessen weiter (Grenze ~1 MB je Aufruf).
const int clipboardMaxTextBytes = 256 * 1024;
const Duration ackRetention = Duration(minutes: 60);
const Duration abandonedUploadAge = Duration(hours: 24);
const Duration seenRetention = Duration(days: 14);

/// So weit dürfen die Uhren von Absender und Empfänger auseinanderliegen.
/// WHY: Fristen folgen der Serveruhr (Geräteuhren können falsch gehen), aber dem Server
/// wird nicht vertraut: er könnte ein altes Element mit frischem Zeitstempel erneut
/// hinlegen.  Deshalb zusätzlich: unterschriebenes `createdAt` gegen die eigene Uhr, mit
/// dieser Toleranz.  Muss kleiner sein als `seenRetention - itemMaxAge`.
const Duration clockSkewTolerance = Duration(hours: 24);
const int historyMaxEntries = 50;

// --- Abruf (D10) ---
const Duration androidForegroundPoll = Duration(seconds: 5);
const List<int> androidBackgroundPollMinutes = <int>[15, 30, 60];
const List<int> desktopPollMinutes = <int>[1, 5, 15, 60];
const Duration dailyCheckInterval = Duration(hours: 24);

/// Fremde Elemente auf dem Server höchstens so oft erneut prüfen.
/// WHY: je Element kostet die Prüfung eine Anfrage; alle 5 s wäre zu viel.
const Duration remoteRecheckInterval = Duration(minutes: 5);

/// So lange nach der letzten Änderung gilt ein Element ohne Manifest als „wird gerade
/// hochgeladen" und wird bei jedem Abruf neu angesehen.  Danach nur noch im Prüfintervall.
/// WHY: ein abgebrochener Upload soll nicht 24 h lang jeden Abruf verteuern.
const Duration incompleteFastRecheck = Duration(minutes: 10);

// --- Zustandsdateien unter Windows (`lib/core/store/json_file.dart`) ---
/// Versuche, solange eine Datei gesperrt ist (Lesen und Ersetzen gleichzeitig, Virenscanner).
/// WHY: Windows ersetzt eine Datei nicht, die gerade ein anderer Ablauf liest.
const int lockedFileAttempts = 10;
const Duration lockedFileRetryDelay = Duration(milliseconds: 20);
