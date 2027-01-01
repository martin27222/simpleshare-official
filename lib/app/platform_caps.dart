// WHAT: Was die Plattform beim Empfang kann: Galerie, Bild in die Zwischenablage (PLAN D11, D12, D32, D46).
// WHY: Einstellungen, Zustellung und Oberfläche fragen dieselbe Stelle; sonst böte eine Taste an, was scheitert.

import 'package:simpleshare/core/protocol/models.dart';

/// Nur Android hat eine Galerie (macOS/Linux/Windows: speichern dort ablehnen).
bool hasGallery(DevicePlatform platform) => platform == DevicePlatform.android;

/// Bilder in der Zwischenablage lesen und setzen können nur Android und macOS.
/// WHY: sonst böte die App „Kopieren" an, das immer scheitert, und das Bild verfiele ungespeichert.
bool hasImageClipboard(DevicePlatform platform) =>
    platform == DevicePlatform.android || platform == DevicePlatform.macos;

/// Gespeicherte Einstellung „Bild kopieren anbieten", auf [platform] begrenzt.
/// WHY: eine ältere Fassung bot es auch auf Linux/Windows an; der alte Wert soll dort nicht wirken.
bool offerImageCopyOn(bool stored, DevicePlatform platform) =>
    stored && hasImageClipboard(platform);
