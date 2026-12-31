// WHAT: Direktweg, Finden und Freunde (PLAN D19, D22, D23, D26, D27, D45).
// WHY: alle Grenzen des Direkt-Ports an einer Stelle, weil sie zusammen die Angriffsfläche bestimmen.

// --- Freunde (PLAN D45, PROTOCOL_FREUNDE.md) ---
/// So lange antwortet der Port nach dem Öffnen von „Freund hinzufügen“ auf `/v1/pair/*`.
/// WHY kurz: außerhalb des Fensters verrät der Port nicht, welche App hier läuft (D26).
const Duration pairWindow = Duration(minutes: 5);

/// Zeit zwischen `commit` und `reveal` eines Versuchs.  WHY: ein halber Versuch belegt einen Platz.
const Duration pairAttemptTimeout = Duration(seconds: 30);

/// Gleichzeitig offene Versuche (eigene und fremde, noch nicht bestätigt).  Weitere → trennen.
/// WHY: jeder Versuch zeigt dem Nutzer Prüfwörter; mehr als eine Handvoll ist ein Angriff.
const int pairMaxPending = 4;

/// Größte Anfrage bzw. Antwort der Kopplung (Visitenkarte mit Name, Schlüssel, Signatur).
const int pairMaxBytes = 2048;

/// Abstand der Suche, solange „Freund hinzufügen“ offen ist.
/// WHY wiederholen: der andere öffnet sein Fenster oft erst ein paar Sekunden später.
const Duration pairSearchEvery = Duration(seconds: 10);

/// Höchstzahl Freunde (Server probiert für `hello` jeden, PLAN D45).
const int maxFriends = 200;

/// Höchstzahl weiterer Geräte, die ein Freund melden darf (F4, PROTOCOL_FREUNDE §4).
/// WHY Grenze: der Server prüft bei jedem `hello` die Liste; ein Freund hat selten mehr Geräte.
const int maxFriendDevices = 16;

/// Freundesliste auf WebDAV höchstens so oft lesen (F4).  Eigene Änderungen gehen sofort.
const Duration friendListReadInterval = Duration(minutes: 1);

// --- Direktweg (D19, D26, D27, PROTOCOL §6) ---
/// Standard-Port des Direkt-Servers; der tatsächliche steht im Adressbuch.
/// Unverifiziert: Belegung bei der IANA nicht geprüft.
const int directDefaultPort = 47115;

/// Feste Ports ab [directDefaultPort] (`lib/core/direct/ports.dart`).
/// WHY 3: je ein Port für bis zu drei Profile mit SimpleShare auf einem Handy; mehr kostet nur Scan-Zeit.
const int directPortCount = 3;

/// Anfrage `hello` ist winzig; mehr wird nicht gelesen.
const int directMaxHelloBytes = 1024;

/// Gleichzeitige TCP-Verbindungen insgesamt.  Weitere werden sofort getrennt.
const int directMaxConnections = 16;
const int directMaxSessions = 32;

/// Je Gerät und Adresse, bei Freunden je Freundschaft.  WHY mehr als eine: Suche (`hello`) und Übertragung laufen nebeneinander.
const int directSessionsPerPeer = 4;
const Duration directSessionIdle = Duration(minutes: 10);

/// So viele Fehlversuche (falscher Schlüssel, ungültige Session, unbekannter Aufruf) je Adresse
/// in diesem Zeitraum; danach wird die Adresse für denselben Zeitraum schon beim Verbinden getrennt.
const int directMaxFailures = 10;
const Duration directFailureWindow = Duration(minutes: 10);

/// Höchstens so viele fehlgeschlagene `hello` mit Freundesschlüssel je Adresse in
/// [directFailureWindow].  WHY deutlich unter [directMaxFailures]: das Gegenüber zählt jedes
/// `hello`, das es nicht öffnen kann; die Suche nach vielen abwesenden Freunden sperrte dieses
/// Gerät sonst bei Fremden und bei einem Freund unter neuer Adresse aus (Fable F1).  Platz bleibt
/// für die Suche nach eigenen Geräten.
const int friendHelloBudget = directMaxFailures ~/ 2;

/// Für so viele Adressen werden Fehlversuche gemerkt; darüber fällt die älteste heraus.
const int directMaxTrackedAddresses = 1024;

/// Verbindung ohne (vollständige) Anfrage wird nach spätestens der doppelten Zeit getrennt.
const Duration directConnectionIdle = Duration(seconds: 30);

/// Längste Pause zwischen zwei Datenstücken eines Anfragekörpers.
const Duration directBodyStall = Duration(seconds: 30);

/// Kommt so lange kein weiterer Chunk, gilt ein direkter Empfang als abgebrochen (nur Anzeige;
/// die Chunks bleiben für das Fortsetzen).  WHY: ein ehrlicher Sender schickt Chunks lückenlos.
const Duration directProgressStall = Duration(minutes: 1);
const Duration directConnectTimeout = Duration(seconds: 2);
const Duration directHelloTimeout = Duration(seconds: 3);

/// Eine direkte Anfrage gilt als abgerissen, wenn so lange kein Byte vorankommt (nicht: so lange
/// dauert).  WHY 10 s: stummer Abriss (WLAN weg ohne Abmeldung) fällt schnell auf; der Empfänger
/// braucht für einen Chunk (Entschlüsseln, Schreiben) weit weniger.
const Duration directStall = Duration(seconds: 10);

/// Halb direkt empfangene Daten bleiben so lange liegen (für Fortsetzen oder Wegwechsel).
const Duration directPartialRetention = Duration(hours: 24);

/// Verschwindet ein unfertiger Eingang so kurz vor Fristende, heißt er „Frist", nicht „vom
/// Absender abgebrochen".  WHY: Geräteuhren gehen bis zu Sekunden falsch; die Zwischenablage
/// lebt nur 2 min.
const Duration vanishedNearEnd = Duration(seconds: 30);

// --- Finden (D22, D23, PROTOCOL §7) ---
const int maxLanAddresses = 5;
const int maxPresenceAddresses = 16;

/// So lange gilt ein erfolgreiches `hello` als „erreichbar" für die Wegwahl.
/// WHY kurz: ein Gerät, das das WLAN verlassen hat, kostet sonst bei jedem Senden einen Timeout.
const Duration reachableMaxAge = Duration(minutes: 2);
const Duration presenceMinInterval = Duration(minutes: 5);

/// Adressbuch höchstens so oft lesen.  WHY: sonst käme bei Abruf alle 5 s je Lauf eine Anfrage dazu.
const Duration addressBookReadInterval = Duration(seconds: 30);
const int scanParallelism = 64;
const Duration scanConnectTimeout = Duration(milliseconds: 400);

/// WHY: jede Suche spricht bis zu 254 Adressen je Netz an; nicht bei jedem Öffnen wiederholen.
const Duration scanMinInterval = Duration(minutes: 1);

/// Version des Releases; CI setzt sie beim Bau (`--dart-define=APP_VERSION=0.1.N`).
/// Leer = lokaler Bau ohne Version (Entwicklungsstand).
const String appVersion = String.fromEnvironment('APP_VERSION');
