// WHAT: Grenzen von Fehlerprotokoll und Debug-Log (UX E1, E2, E4).
// WHY: Aufbewahrung und Größe der Protokolle sind Datenschutz-Entscheidungen.

// --- Fehlerprotokoll und Debug-Log (UX E1, E2, E4; cc bei Bedarf § Fehlerbehandlung/Logging) ---
/// WHY Grenzen: Ringpuffer ohne Server; Fehler werden oft Wochen später gemeldet (Owner 2026-12-26).
const int errorLogMaxEntries = 500;
const Duration errorLogMaxAge = Duration(days: 30);

/// Debug-Log: eingeschaltet so lange, dann aus und gelöscht.  WHY: ein vergessenes Log liefe sonst endlos.
const Duration debugLogDuration = Duration(hours: 24);

/// Höchstgröße der Debug-Log-Datei; darüber bleibt die neuere Hälfte.  WHY 1 MB = 1000 × 1000 Bytes wie in der cc.
const int debugLogMaxBytes = 2 * 1000 * 1000;

/// Höchstlänge einer Zeile im Debug-Log (Zeichen, nach dem Schwärzen).  WHY: eine Riesenzeile verdrängte sonst die übrigen.
const int debugLogMaxLine = 1000;

/// Drossel: höchstens so viele Einträge je Minute.  WHY: eine Fehlerschleife (z. B. Abruf alle
/// 5 s) füllte sonst den Puffer mit Kopien und verdrängte den ersten, aufschlussreichen Fehler.
const int errorLogPerMinute = 10;

/// Gleicher Fehler (Art, Ablauf, Text) innerhalb dieser Zeit = derselbe Eintrag.
const Duration errorLogRepeatWindow = Duration(hours: 1);

/// Rückgängig statt Nachfrage (UX D1): so lange wartet die Ausführung.
const Duration undoDelay = Duration(seconds: 5);

/// Schutz gegen Endlosschleifen im Sync-Lauf (entscheiden → ausführen → neu lesen).
const int maxSyncRounds = 50;

/// Ordner im App-Datenordner, der bei einem Gerät ohne Konto den Server vertritt (Plan F_freunde E1).
const String localServerDir = 'local_server';
