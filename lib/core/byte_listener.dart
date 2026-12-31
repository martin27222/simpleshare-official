// WHAT: Rückmeldung „so viele Bytes sind durch" für den Fortschritt – gemeinsam für WebDAV und Direktweg.
// WHY: eigene Datei: beide Transporte brauchen sie, keiner soll vom anderen abhängen.

/// Erfährt, wie viele Bytes gerade übertragen wurden.
typedef ByteListener = void Function(int bytes);

/// Für Übertragungen ohne Anzeige (Metadaten).
void ignoreBytes(int _) {}
