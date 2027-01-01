// WHAT: Einstieg: verbindet Plattform, Ablaufsteuerung und Oberfläche.
// WHY: so dünn: läuft auch ohne Fenster (Hintergrund-Abruf, Empfangsdienst starten dieselbe Dart-Seite); alles Weitere steckt in `AppController`.

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/platform/channel_platform.dart';
import 'package:simpleshare/platform/fast_aead.dart';
import 'package:simpleshare/ui/app.dart';
import 'package:simpleshare/ui/licenses.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final bool fastCrypto = await enableFastAead();
  final AppController controller = AppController(
    platform: ChannelPlatform(
      kind: _kind(),
      strings: () => stringsForLanguage(PlatformDispatcher.instance.locale.languageCode),
    ),
  );
  registerOwnLicenses();
  runApp(SimpleShareApp(controller: controller, fastCrypto: fastCrypto));
  unawaited(controller.start());
}

DevicePlatform _kind() {
  if (Platform.isAndroid) {
    return DevicePlatform.android;
  }
  if (Platform.isMacOS) {
    return DevicePlatform.macos;
  }
  if (Platform.isLinux) {
    return DevicePlatform.linux;
  }
  if (Platform.isWindows) {
    return DevicePlatform.windows;
  }
  throw UnsupportedError('Plattform ${Platform.operatingSystem} wird noch nicht unterstützt');
}
