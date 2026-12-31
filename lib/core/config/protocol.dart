// WHAT: Protokoll, Größen und Schlüsselableitung (PLAN D2, D8, D9).
// WHY: Werte, die alle Geräte gleich kennen müssen, stehen beisammen.

// --- Protokoll ---
const int protocolVersion = 1;

/// Ordner auf dem WebDAV-Server (PROTOCOL §1).
const String serverRoot = 'SimpleShare/v$protocolVersion';

/// Unverifiziert bis Spike R1.
const String defaultWebDavUrl = 'https://myfiles.fastmail.com/';

// --- Größen (D8, D9) ---
const int chunkBytes = 8 * 1024 * 1024;

/// Obergrenze des Protokolls: größere Manifeste nimmt kein Gerät an.
/// WHY fest und über allen wählbaren Grenzen: Empfänger kennen die Einstellung des Senders nicht.
const int maxItemBytes = 50 * 1000 * 1000 * 1000;

/// Höchstgröße je Datei auf dem Direktweg (WLAN/Tailscale); größere lehnt schon das Teilen ab.
/// WHY 10 GB (Nutzer, 2026-12-06): auch lange Videos; Daten laufen ohnehin in Chunks.
const int directMaxBytesDefault = 10 * 1000 * 1000 * 1000;
const List<int> directMaxBytesChoices = <int>[
  1000 * 1000 * 1000,
  2 * 1000 * 1000 * 1000,
  5 * 1000 * 1000 * 1000,
  directMaxBytesDefault,
  20 * 1000 * 1000 * 1000,
  maxItemBytes,
];

/// Höchstgröße je Datei über WebDAV; größere warten auf einen direkten Weg.
/// WHY 1 GB (Nutzer, 2026-12-06): schont das Fastmail-Kontingent (R1b: 20 GB/Tag, 10 GB Speicher).
/// WHY bis 50 GB wählbar (Nutzer, 2026-12-08): Server ohne Kontingent (Hetzner, R1c).
const int webdavMaxBytesDefault = 1000 * 1000 * 1000;
const List<int> webdavMaxBytesChoices = <int>[
  250 * 1000 * 1000,
  500 * 1000 * 1000,
  webdavMaxBytesDefault,
  2 * 1000 * 1000 * 1000,
  5 * 1000 * 1000 * 1000,
  10 * 1000 * 1000 * 1000,
  20 * 1000 * 1000 * 1000,
  maxItemBytes,
];

/// Ohne WLAN (getaktetes Netz) ab dieser Größe erst nach Rückfrage senden bzw. laden (D9).
/// WHY 200 MB (Nutzer, 2026-12-05): Fotos und kurze Videos gehen ohne Frage durch.
const int largeAskBytesDefault = 200 * 1000 * 1000;

/// Wählbare Grenzen; 1 GB = Standard von [webdavMaxBytesDefault] → fast nie fragen.
const List<int> largeAskBytesChoices = <int>[
  50 * 1000 * 1000,
  100 * 1000 * 1000,
  largeAskBytesDefault,
  500 * 1000 * 1000,
  1000 * 1000 * 1000,
];

/// AES-GCM: Nonce 12 + Tag 16 (PROTOCOL §3).
const int aeadOverheadBytes = 28;

/// Obergrenze für Manifest, DeviceRecord, ACK, group.json.
/// WHY: ein bösartiger Server darf den Speicher nicht füllen.
const int maxMetaBytes = 64 * 1024;

/// Längste Server-Adresse im Umzugs-Hinweis.  WHY Grenze: kommt vom Server, wird angezeigt.
const int maxMoveUrlLength = 2048;

/// Ein Umzugs-Hinweis gilt nur, wenn er höchstens so viel älter ist als der eigene Wechsel auf
/// den aktuellen Server.  WHY Spielraum: Uhren der Geräte gehen verschieden; WHY überhaupt:
/// nach einem Rückumzug darf ein alter Hinweis nicht wieder wegschicken (PLAN D41).
const Duration moveNoticeSkew = Duration(minutes: 10);
const int maxListingBytes = 4 * 1024 * 1024;
const int maxNameLength = 255;

/// WHY: Chunk-Namen haben fünf Stellen (PROTOCOL §1).  Ohne Grenze könnte ein Manifest mit
/// winzigen Chunks Millionen Einträge erzwingen.
const int maxChunkCount = 100000;

// --- Schlüsselableitung (D2, Spike R5) ---
const int argon2MemoryKiB = 64 * 1024;
const int argon2Iterations = 3;
const int argon2Parallelism = 1;
const int kdfSaltBytes = 16;

/// Grenzen für Parameter aus group.json (Klartext, vom Server lieferbar).
/// WHY oben: Speicher-/Zeit-Angriff über riesige Werte.  WHY unten: kein
/// Beitritt mit geschwächter Ableitung (Minimum = OWASP-Empfehlung 19 MiB, t=2).
const int argon2MinMemoryKiB = 19 * 1024;
const int argon2MaxMemoryKiB = 256 * 1024;
const int argon2MinIterations = 2;
const int argon2MaxIterations = 10;
const int argon2MaxParallelism = 4;

const int groupCodeWords = 7;
const int verificationCodeWords = 4;
