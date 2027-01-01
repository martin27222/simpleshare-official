// WHAT: Dart-Seite der Plattform-Schnittstelle für Android, macOS, Linux und Windows: reicht jeden Auftrag über EINEN Kanal an die native Seite und übersetzt deren Meldungen in typisierte Absichten.
// WHY: eine Klasse für alle, weil der Kanal derselbe Vertrag ist; zwei Kopien liefen auseinander.
// Keine Logik: die native Seite führt aus, `lib/app` entscheidet; hier werden nur Formate gewandelt.
// Feldnamen müssen zu `Bridge.kt`, `Bridge.swift`, `linux/runner/bridge_calls.cc` (Dart → Linux) bzw. `bridge.cc` (Linux → Dart) UND `windows/runner/bridge_calls.cpp` bzw. `bridge.cpp` passen.

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/platform/wifi_report.dart';

const MethodChannel _channel = MethodChannel('simpleshare/platform');

/// Antwort der nativen Seite als geprüfte Map (Schlüssel = Text).
Map<String, Object?> _map(Object? value) => switch (value) {
  final Map<Object?, Object?> map => map.map(
    (Object? k, Object? v) =>
        MapEntry<String, Object?>(k is String ? k : throw const FormatException('Schlüssel'), v),
  ),
  _ => throw const FormatException('Plattform: Objekt erwartet'),
};

List<IncomingFile> _files(Object? value) => switch (value) {
  final List<Object?> list => <IncomingFile>[
    for (final Map<String, Object?> file in list.map(_map))
      IncomingFile(
        path: readField<String>(file, 'path'),
        name: readField<String>(file, 'name'),
        mime: readOptional<String>(file, 'mime'),
      ),
  ],
  _ => throw const FormatException('Plattform: Liste erwartet'),
};

/// `{text}` oder `{files}` → geteilter Inhalt.  [fromClipboard]: Dateien stammen aus der Zwischenablage.
Shared? _shared(Map<String, Object?> map, {required bool fromClipboard}) {
  if (map['files'] != null) {
    final List<IncomingFile> files = _files(map['files']);
    // WHY fehlend = 0: nur Windows meldet Ausgelassenes; die anderen übergeben nie Ordner.
    final int skipped = readOptional<int>(map, 'skipped') ?? 0;
    return files.isEmpty && skipped == 0
        ? null
        : SharedFiles(files, fromClipboard: fromClipboard, skipped: skipped);
  }
  return switch (readOptional<String>(map, 'text')) {
    null || '' => null,
    final String text => SharedText(text),
  };
}

class _KeystoreSecrets implements SecretStore {
  const _KeystoreSecrets();

  @override
  Future<String?> read(String key) =>
      _channel.invokeMethod<String>('secretRead', <String, Object?>{'key': key});

  @override
  Future<void> write(String key, String value) =>
      _channel.invokeMethod<void>('secretWrite', <String, Object?>{'key': key, 'value': value});

  @override
  Future<void> delete(String key) =>
      _channel.invokeMethod<void>('secretDelete', <String, Object?>{'key': key});
}

class ChannelPlatform implements AppPlatform {
  /// [strings] liefert die Texte in der aktuellen Sprache des Systems (für Benachrichtigungen
  /// und das Menü in der Menüleiste).
  ChannelPlatform({required this.kind, required this.strings}) {
    _channel.setMethodCallHandler(_onCall);
  }

  @override
  final DevicePlatform kind;

  final Strings Function() strings;
  final StreamController<PlatformIntent> _intents = StreamController<PlatformIntent>.broadcast();
  final StreamController<void> _networkChanges = StreamController<void>.broadcast();
  Future<void> Function()? _backgroundSync;

  @override
  SecretStore get secrets => const _KeystoreSecrets();

  @override
  Stream<PlatformIntent> get intents => _intents.stream;

  @override
  Stream<void> get networkChanges => _networkChanges.stream;

  @override
  void onBackgroundSync(Future<void> Function() run) => _backgroundSync = run;

  /// WHY Texte und Tastenkürzel mitgeben: das Menü in der Menü- bzw. Leiste (macOS PLAN D15, Linux
  /// D32) lebt auf der nativen Seite, Texte und Schwellen aber nur in Dart.  Android liest die
  /// Angaben nicht, Linux nur das Menü (Tastenkürzel richtet dort das System ein).
  @override
  Future<void> ready() {
    final Strings s = strings();
    return _channel.invokeMethod<void>('ready', <String, Object?>{
      'menu': <String, String>{
        'open': s.menuOpen,
        'sendClipboard': s.sendClipboard,
        'sendFile': s.sendFile,
        'syncNow': s.syncNow,
        'quit': s.menuQuit,
      },
      'hotkey': <String, Object?>{
        'keyCode': config.macClipboardHotkey.keyCode,
        'command': config.macClipboardHotkey.command,
        'option': config.macClipboardHotkey.option,
        'control': config.macClipboardHotkey.control,
        'shift': config.macClipboardHotkey.shift,
      },
    });
  }

  // --- nativ → Dart ---

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'intent':
        final PlatformIntent? intent = _intent(_map(call.arguments));
        if (intent != null) {
          _intents.add(intent);
        }
      case 'networkChanged':
        _networkChanges.add(null);
      case 'backgroundSync':
        await _backgroundSync?.call();
      default:
        throw MissingPluginException('Unbekannter Aufruf ${call.method}');
    }
    return null;
  }

  PlatformIntent? _intent(Map<String, Object?> map) {
    switch (readField<String>(map, 'type')) {
      case 'share':
        final Shared? shared = _shared(map, fromClipboard: false);
        return shared == null
            ? null
            : ShareIntent(shared, shortcutDeviceId: readOptional<String>(map, 'shortcut'));
      case 'clipboard':
        return const ClipboardIntent();
      case 'notice':
        return NoticeIntent(
          readEnum(map, 'action', NoticeAction.values),
          itemId: readOptional<String>(map, 'itemId'),
        );
      default:
        throw const FormatException('Plattform: unbekannte Absicht');
    }
  }

  // --- Dart → nativ ---

  @override
  Future<Directory> dataDir() async =>
      Directory(readField<String>(_map(await _channel.invokeMethod<Object?>('dirs')), 'files'));

  @override
  Future<String> deviceName() async =>
      await _channel.invokeMethod<String>('deviceName') ??
      (throw const FormatException('Plattform: Gerätename fehlt'));

  @override
  Future<void> saveFile(
    File data, {
    required String name,
    required String mime,
    required SaveTarget target,
  }) => _channel.invokeMethod<void>('saveFile', <String, Object?>{
    'path': data.path,
    'name': name,
    'mime': mime,
    ...switch (target) {
      SaveToDownloads() => <String, Object?>{'target': 'downloads'},
      SaveToGallery() => <String, Object?>{'target': 'gallery'},
      SaveToFolder(:final String folder) => <String, Object?>{'target': 'folder', 'folder': folder},
    },
  });

  @override
  Future<void> setClipboardText(String text) =>
      _channel.invokeMethod<void>('setClipboardText', <String, Object?>{'text': text});

  @override
  Future<void> setClipboardImage(File data, {required String mime}) => _channel.invokeMethod<void>(
    'setClipboardImage',
    <String, Object?>{'path': data.path, 'mime': mime},
  );

  @override
  Future<void> scheduleClipboardClear(Duration after) => _channel.invokeMethod<void>(
    'scheduleClipboardClear',
    <String, Object?>{'ms': after.inMilliseconds},
  );

  @override
  Future<Shared?> readClipboard() async =>
      switch (await _channel.invokeMethod<Object?>('readClipboard')) {
        null => null,
        final Object value => _shared(_map(value), fromClipboard: true),
      };

  @override
  Future<void> showNotice(Notice notice) {
    final NoticeText text = strings().notice(notice);
    return _channel.invokeMethod<void>('showNotice', <String, Object?>{
      'key': notice.key,
      'title': text.title,
      'text': text.body,
      'action': noticeAction(notice).name,
      'itemId': noticeItemId(notice),
    });
  }

  @override
  Future<void> cancelNotice(String key) =>
      _channel.invokeMethod<void>('cancelNotice', <String, Object?>{'key': key});

  @override
  Future<void> requestNotifications() => _channel.invokeMethod<void>('requestNotifications');

  @override
  Future<NetworkFacts> network() async {
    final Map<String, Object?> facts = _map(await _channel.invokeMethod<Object?>('network'));
    return NetworkFacts(
      interfaces: <LocalInterface>[
        for (final Map<String, Object?> interface in readField<List<Object?>>(
          facts,
          'interfaces',
        ).map(_map))
          _interface(interface),
      ],
      metered: readField<bool>(facts, 'metered'),
    );
  }

  LocalInterface _interface(Map<String, Object?> entry) {
    final Transport transport = readEnum(entry, 'transport', Transport.values);
    return LocalInterface(
      ip: readField<String>(entry, 'ip'),
      transport: transport,
      prefixLength: readOptional<int>(entry, 'prefix'),
      wifi: transport == Transport.wifi ? readWifi(entry, kind) : null,
    );
  }

  @override
  Future<void> applyBackground(BackgroundPlan plan) {
    final Strings s = strings();
    return _channel.invokeMethod<void>('applyBackground', <String, Object?>{
      'pollMinutes': plan.pollMinutes,
      'receiveService': plan.receiveService,
      'readsWifiName': plan.readsWifiName,
      'serviceTitle': s.serviceTitle,
      'serviceText': s.serviceText,
    });
  }

  @override
  Future<void> setShareTargets(List<ShareTarget> targets) =>
      _channel.invokeMethod<void>('setShareTargets', <String, Object?>{
        'targets': <Map<String, String>>[
          for (final ShareTarget target in targets)
            <String, String>{'id': target.deviceId, 'name': target.name},
        ],
      });

  @override
  Future<List<IncomingFile>?> pickFiles() async =>
      switch (await _channel.invokeMethod<Object?>('pickFiles')) {
        null => null,
        final Object value => _files(value),
      };

  @override
  Future<PickedFolder?> pickFolder({String? initial}) async {
    final Object? value = await _channel.invokeMethod<Object?>('pickFolder', <String, Object?>{
      'initial': initial,
    });
    if (value == null) {
      return null;
    }
    final Map<String, Object?> map = _map(value);
    return PickedFolder(
      folder: readField<String>(map, 'folder'),
      label: readField<String>(map, 'label'),
    );
  }

  @override
  Future<void> continueInBackground() => _channel.invokeMethod<void>('syncSoon');

  @override
  Future<void> shareText(String text) =>
      _channel.invokeMethod<void>('shareText', <String, Object?>{'text': text});

  @override
  Future<void> leave() => _channel.invokeMethod<void>('moveToBack');

  /// WHY nur Desktop: dort läuft die App ohne Fenster weiter (Menüleiste/Leiste, Tastenkürzel).
  /// Android öffnet das Fenster selbst, sobald etwas geteilt wird.
  @override
  Future<void> showApp() => switch (kind) {
    DevicePlatform.macos ||
    DevicePlatform.linux ||
    DevicePlatform.windows => _channel.invokeMethod<void>('showWindow'),
    DevicePlatform.android => Future<void>.value(),
  };

  /// Antwort von Kotlin: `{ssid, passphrase}` oder `{error: <HotspotError.name>}`.
  /// WHY nur Android: Mac/Linux treten einem Hotspot nur bei (H1); Swift/C++ kennen die Methode nicht.
  @override
  Future<HotspotStart> startHotspot() async {
    if (kind != DevicePlatform.android) {
      return const HotspotDown(HotspotError.unsupported);
    }
    final Map<String, Object?> reply = _map(await _channel.invokeMethod<Object?>('hotspotStart'));
    return switch (readOptional<String>(reply, 'error')) {
      null => HotspotUp(
        ssid: readField<String>(reply, 'ssid'),
        passphrase: readField<String>(reply, 'passphrase'),
      ),
      _ => HotspotDown(readEnum(reply, 'error', HotspotError.values)),
    };
  }

  @override
  Future<void> stopHotspot() => switch (kind) {
    DevicePlatform.android => _channel.invokeMethod<void>('hotspotStop'),
    DevicePlatform.macos || DevicePlatform.linux || DevicePlatform.windows => Future<void>.value(),
  };

  @override
  Future<void> openWifiSettings() => switch (kind) {
    DevicePlatform.android => _channel.invokeMethod<void>('openWifiPanel'),
    DevicePlatform.macos || DevicePlatform.linux || DevicePlatform.windows => Future<void>.value(),
  };

  @override
  Future<WifiPermission> allowWifiName() async {
    switch (kind) {
      case DevicePlatform.android || DevicePlatform.macos:
        final String? answer = await _channel.invokeMethod<String>('wifiNameAllow');
        return WifiPermission.values.firstWhere(
          (WifiPermission p) => p.name == answer,
          orElse: () => throw StateError('wifiNameAllow: unbekannte Antwort $answer'),
        );
      case DevicePlatform.linux || DevicePlatform.windows:
        // WHY granted: Linux liest den Namen ohne Recht (NetworkManager).  Windows kennt kein
        // Recht je App zum Erfragen; fehlt die Standort-Freigabe, meldet es `locationOff`
        // (→ [openLocationSettings]).
        return WifiPermission.granted;
    }
  }

  @override
  Future<void> openPermissionSettings() => switch (kind) {
    DevicePlatform.android ||
    DevicePlatform.macos => _channel.invokeMethod<void>('permissionSettings'),
    DevicePlatform.linux || DevicePlatform.windows => Future<void>.value(),
  };

  @override
  Future<void> openLocationSettings() => switch (kind) {
    DevicePlatform.android ||
    DevicePlatform.macos ||
    DevicePlatform.windows => _channel.invokeMethod<void>('locationSettings'),
    DevicePlatform.linux => Future<void>.value(),
  };

  @override
  Future<String> networkDiagnosis() async {
    switch (kind) {
      case DevicePlatform.android:
        // WHY leer statt Fehler: der Befund ergänzt nur eine Fehlermeldung und darf sie nie
        // ersetzen.
        try {
          return await _channel.invokeMethod<String>('networkDiagnosis') ?? '';
        } on PlatformException catch (e) {
          Log.d('platform', 'Netz-Befund gescheitert: ${e.code}');
          return '';
        }
      case DevicePlatform.macos || DevicePlatform.linux || DevicePlatform.windows:
        return '';
    }
  }
}
