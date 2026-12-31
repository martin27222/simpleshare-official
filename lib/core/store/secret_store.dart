// WHAT: Schnittstelle zum sicheren Speicher des Geräts (Schlüssel, App-Passwort).
// WHY: nur Schnittstelle: der Kern bleibt reines Dart; die Plattform bindet `flutter_secure_storage` an (P2), Tests einen Speicher im Arbeitsspeicher.

/// Erlaubte Namen der Einträge: nur `a`–`z`, 1–32 Zeichen.  WHY: Android (`SecretBox.kt`) legt je
/// Eintrag eine Datei an und lässt aus Sicherheitsgründen nur diese Zeichen zu.
final RegExp secretNamePattern = RegExp(r'^[a-z]{1,32}$');

abstract interface class SecretStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}
