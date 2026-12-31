// WHAT: Schaltet AES-256-GCM auf die Krypto des Betriebssystems um (PLAN R5: Android, macOS).
// WHY: reines Dart schafft ~8,5 MiB/s; auf dem Direktweg wäre das die Bremse.  Linux bleibt bei Dart.

import 'dart:io';

import 'package:cryptography_flutter/cryptography_flutter.dart';
import 'package:flutter/services.dart';
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/log.dart';

const String _tag = 'aead';

/// `true` = die Plattform rechnet.  `false` = reines Dart (Plattform ohne Unterstützung, oder
/// ihre Ausgabe hat die Formatprüfung nicht bestanden – dann langsam, aber richtig).
Future<bool> enableFastAead() async {
  if (!Platform.isAndroid && !Platform.isMacOS) {
    return false;
  }
  try {
    await useAeadCipher(FlutterAesGcm(secretKeyLength: aeadKeyBytes, fallback: dartAeadCipher));
    return true;
  } on StateError catch (e) {
    Log.d(_tag, 'Plattform-AES abgelehnt: $e');
  } on PlatformException catch (e) {
    Log.d(_tag, 'Plattform-AES nicht nutzbar: $e');
  } on MissingPluginException catch (e) {
    Log.d(_tag, 'Plattform-AES fehlt: $e');
  }
  return false;
}
