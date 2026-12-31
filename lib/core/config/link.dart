// WHAT: Grenzen und Fristen der Links für andere (PLAN_PUBLIC_LINKS).
// WHY: Fristen der Links sind Datenschutz-Entscheidungen und gehören an eine Stelle.

// --- Link für andere (PLAN_PUBLIC_LINKS) ---
/// Ordner unter dem WebDAV-Konto, den die Website zeigt (L1).  Nur Voreinstellung.
const String linkDefaultUploadDir = 'publicsharing';

/// Wählbare Gültigkeit in Tagen (L7).
const List<int> linkTtlDays = <int>[1, 7, 14, 30];

/// Wählbarer Nachlauf nach dem Schließen der App in Sekunden: so lange bleibt der Empfang
/// wie bei offener App (PLAN D27).  WHY 30 s: kurzer App-Wechsel soll nichts umstellen.
const List<int> backgroundGraceChoices = <int>[0, 10, 30, 60, 120, 300];
const int backgroundGraceDefaultSeconds = 30;

/// Höchstens so viele vertraute WLANs (PLAN D27).  WHY Grenze: `settings.json` wird bei jedem
/// Start ganz gelesen; mehr Einträge braucht kein Mensch.
const int trustedWifiMax = 50;

/// Längster WLAN-Name in Bytes (UTF-8), wie IEEE 802.11 ihn erlaubt.
const int wifiNameMaxBytes = 32;
const int linkTtlDefaultDays = 7;

/// Ab dieser Größe warnt die App vor dem Hochladen (L10, Fastmail-Kontingent PLAN R1b).
const int linkWarnBytesDefault = 2 * 1000 * 1000 * 1000;

/// Kleinste erlaubte Stückgröße im Kopf eines Links.  WHY: begrenzt die Zahl der Abrufe einer
/// gefälschten Kopfzeile auf 65 536 (4 GiB / 64 KiB); die App nutzt immer [chunkBytes].
const int linkMinChunkBytes = 64 * 1024;

const List<int> linkWarnBytesChoices = <int>[
  500 * 1000 * 1000,
  1000 * 1000 * 1000,
  linkWarnBytesDefault,
  4 * 1000 * 1000 * 1000,
];

/// Harte Obergrenze.  WHY: ZIP ohne ZIP64 kann höchstens 4 GiB − 1 (L10).
const int linkMaxBytes = 0xFFFFFFFF;

/// Höchstzahl Dateien, die ein Link einzeln enthält; mehr → ein ZIP.  WHY: bei mehr hilft einzeln
/// Speichern nicht mehr, und der Kopf bleibt unter [linkHeadMaxBytes].
const int linkMaxFiles = 200;

/// Längster Dateityp im Kopf.  WHY: begrenzt den Kopf (RFC 6838: je Teil höchstens 127 Zeichen).
const int linkMaxMimeLength = 255;

/// Größter verschlüsselter Kopf; die Seite liest nicht mehr (assets/publiclink/index.html).
/// WHY 256 KiB: 200 Namen à 255 Zeichen (bis 3 Byte je Zeichen) + Typ passen sicher hinein.
const int linkHeadMaxBytes = 256 * 1024;

/// Höchstzahl Dateien in einem ZIP.  WHY: ZIP ohne ZIP64 kennt höchstens 65535 Einträge.
const int linkMaxZipEntries = 65535;

/// Unfertige Links (ohne head.bin, ohne Eintrag) werden danach gelöscht.
const Duration linkAbandonedAge = Duration(hours: 24);

/// Obergrenze beim Lesen der eigenen Entschlüsselungsseite vom Server (L6b).
const int linkPageMaxBytes = 256 * 1024;

/// Pausen vor dem 2. und 3. öffentlichen Abruf der Testdatei bei der Einrichtung (L2).
/// WHY: ein einzelner Aussetzer (Netz, DNS, Website noch nicht aktuell) ließ die Einrichtung
/// scheitern, ein zweiter Versuch Sekunden später klappte (Nutzer, 2026-12-25).
const List<Duration> linkProbeRetryDelays = <Duration>[Duration(seconds: 2), Duration(seconds: 4)];
