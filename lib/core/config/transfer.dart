// WHAT: Zeitlimits, Wegwechsel und Fortschrittsanzeige einer Übertragung (PLAN D38).
// WHY: Grenzen der Übertragung an einer Stelle prüfbar.

// --- Technik ---
const Duration metaRequestTimeout = Duration(seconds: 30);
const Duration chunkRequestTimeout = Duration(minutes: 5);

/// So oft prüft eine laufende Übertragung, ob ein schnellerer Weg da ist (Tailnet → WLAN,
/// WebDAV → direkt); gewechselt wird an der nächsten Chunk-Grenze (PLAN D38).
const Duration routeUpgradeCheck = Duration(seconds: 5);

/// Nach einem gescheiterten Direktversuch: Pausen vor jeder weiteren Runde WLAN → Tailnet,
/// erst danach WebDAV.  WHY: ein kurzer Abriss (App-Wechsel, Funkloch) soll nicht sofort auf
/// WebDAV gehen – der Direktweg setzt beim letzten Chunk fort, WebDAV beginnt bei 0.
const List<Duration> directRetryPauses = <Duration>[
  Duration(seconds: 1),
  Duration(seconds: 2),
  Duration(seconds: 3),
];

/// Höchstens so viele Chunks warten auf die Prüfsumme im Nebenrechner (`HashWorker`).
/// WHY: bremst nur, wenn das Netz schneller ist als SHA-256; begrenzt den Speicher (4 × 8 MB).
const int hashQueueChunks = 4;

// --- Fortschritt (Anzeige) ---
/// Höchstens so oft meldet der Fortschritt eine Änderung an die Oberfläche.
const Duration progressRefresh = Duration(milliseconds: 250);

/// Aktuelle Geschwindigkeit = Mittel über dieses Fenster.
/// WHY einige Sekunden: Chunks kommen in Schüben; kürzer zappelt die Zahl.
const Duration liveRateWindow = Duration(seconds: 3);

/// Erst ab so viel gemessener Zeit gibt es eine aktuelle Geschwindigkeit.
const Duration liveRateMinSpan = Duration(seconds: 1);

/// Körper großer Übertragungen geht in Stücken dieser Größe raus; nach jedem wird gezählt.
/// WHY: so oft kann der Balken frühestens weiterrücken; kleiner = mehr Aufrufe ohne Nutzen.
const int progressSliceBytes = 64 * 1024;

/// Verlauf: so viele gescheiterte Wege je Element werden gemerkt (Fehlersuche).
/// WHY 5: genug für WLAN → Tailscale mit Wiederholungen, die Datei bleibt klein.
const int wayFailuresKept = 5;
