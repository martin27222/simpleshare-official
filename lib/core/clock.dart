// WHAT: Uhr als Parameter für alle Fristen und Zeitstempel.
// WHY: Fristen (2 min, 60 min, 7 Tage) müssen im Test stellbar sein.

typedef Clock = DateTime Function();

DateTime systemClock() => DateTime.now().toUtc();
