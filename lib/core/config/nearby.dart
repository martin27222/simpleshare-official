// WHAT: Grenzen für „Mit Person in der Nähe teilen“ über den Browser (PLAN D42).
// WHY: der Browser-Server ist offen im WLAN; seine Grenzen müssen prüfbar beisammen stehen.

// --- Mit Person in der Nähe teilen (Browser, D42) ---
/// Ohne Anfrage so lange → Sitzung zu, Hotspot aus.  WHY 6 min (Nutzer, 2026-12-16): 2 min waren
/// im Alltag zu knapp (QR scannen, WLAN wählen, Dateien suchen).
const Duration browserIdle = Duration(minutes: 6);

/// Höchstdauer einer Sitzung, auch bei laufender Übertragung.  WHY: wer das Token hat, soll den
/// Port nicht beliebig lange offen halten (10 GB bei 64 KB/s Mindesttempo ≈ 43 h → Deckel).
const Duration browserSessionMax = Duration(hours: 1);

/// Rückfrage beim Empfänger ohne Antwort → abgelehnt (U4).
const Duration browserDecisionTimeout = Duration(minutes: 2);

/// Hochladen: so lange ohne Daten → Abbruch.  WHY: ein stehender Upload hielte die Sitzung offen.
const Duration browserStall = Duration(seconds: 30);

/// Hoch- und Herunterladen: Frist = Grundzeit + Größe / Mindesttempo.  WHY: ein Browser, der
/// kaum noch sendet oder liest, hielte die Verbindung sonst beliebig lange offen.
const Duration browserTransferBase = Duration(minutes: 1);
const int browserTransferMinBytesPerSecond = 64 * 1024;

/// Kleine Anfragen (Info, Abruf, „fertig"): ganzer Inhalt in dieser Frist.  WHY: wer nur das
/// Token kennt, belegte sonst mit einem Byte alle 29 s die Anfrage-Plätze.
const Duration browserRequestLimit = Duration(seconds: 10);

/// Höchstens so viele Anfragen gleichzeitig; weitere werden ohne Antwort getrennt.
const int browserMaxRequests = 8;

/// Offene Verbindungen je Sitzung und je Absender; weitere werden vor dem ersten Byte getrennt.
/// WHY: im WLAN erreicht jeder Teilnehmer den Port, nicht nur Hotspot-Gäste.  WHY 6 je Absender:
/// so viele Verbindungen öffnet ein Browser höchstens je Server.
const int browserMaxConnections = 16;
const int browserMaxConnectionsPerPeer = 6;

/// Klartext je Chunk (Hoch- und Herunterladen).  WHY 4 MiB: wenige Anfragen, der Browser hält
/// je Anfrage nur einen Chunk im Speicher; der Server höchstens [browserMaxRequests] Chunks.
const int browserChunkBytes = 4 * 1024 * 1024;

/// Größte Datei an einen Browser (Einstellung).  WHY eigene Grenze: der Browser entschlüsselt
/// im Speicher (Blob); Speichern als Strom bräuchte HTTPS.  WHY 1 GB (Nutzer, 2026-12-16).
/// Unverifiziert: 1 GB als Blob auf iPhone-Safari.
const int browserSendMaxBytesDefault = 1000 * 1000 * 1000;
const List<int> browserSendMaxBytesChoices = <int>[
  100 * 1000 * 1000,
  250 * 1000 * 1000,
  500 * 1000 * 1000,
  browserSendMaxBytesDefault,
  2 * 1000 * 1000 * 1000,
];

/// So lange bleibt ein Ergebnis ohne Text sichtbar, dann schließt der Bildschirm.
const Duration browserResultShown = Duration(seconds: 3);

/// Höchstens so viele Dateien je Sitzung.
const int browserMaxFiles = 200;

/// Höchstgröße der Ankündigung (JSON) und des Texts darin.
const int browserAnnounceMaxBytes = 64 * 1024;
const int browserTextMaxBytes = 32 * 1024;

/// So lange auf die Adresse des eben gestarteten App-Hotspots warten (H1).
const Duration hotspotAddressWait = Duration(seconds: 15);
