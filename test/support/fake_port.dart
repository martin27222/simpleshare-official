// WHAT: Nachbau des Betriebssystems für Tests der App-Schicht: merkt sich, was die App von ihm wollte.
// WHY: so lässt sich der ganze Ablauf (empfangen → speichern/kopieren → Hinweis) ohne Gerät prüfen.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/protocol/models.dart';

import 'harness.dart';

class SavedFile {
  SavedFile(this.name, this.mime, this.target, this.bytes);

  final String name;
  final String mime;
  final SaveTarget target;
  final Uint8List bytes;
}

/// WLAN mit der Adresse 127.0.0.1 (Tests sprechen über Loopback).
const NetworkFacts loopbackWifi = NetworkFacts(
  interfaces: <LocalInterface>[LocalInterface(ip: '127.0.0.1', transport: Transport.wifi)],
  metered: false,
);

class FakePort implements PlatformPort {
  NetworkFacts facts = loopbackWifi;

  /// So viele Speicherversuche scheitern noch.
  int failSaves = 0;

  final List<SavedFile> saved = <SavedFile>[];
  final List<Notice> notices = <Notice>[];
  final List<String> cancelled = <String>[];
  final List<BackgroundPlan> background = <BackgroundPlan>[];
  final List<List<ShareTarget>> shareTargets = <List<ShareTarget>>[];
  final List<Duration> clipboardClears = <Duration>[];
  String? clipboardText;
  Uint8List? clipboardImage;
  String? clipboardImageMime;

  final StreamController<void> _networkChanges = StreamController<void>.broadcast();

  /// Das Netz wechselt.
  void changeNetwork(NetworkFacts next) {
    facts = next;
    _networkChanges.add(null);
  }

  List<T> noticesOf<T extends Notice>() => notices.whereType<T>().toList();

  @override
  Future<void> saveFile(
    File data, {
    required String name,
    required String mime,
    required SaveTarget target,
  }) async {
    if (failSaves > 0) {
      failSaves--;
      throw const FileSystemException('Speicher voll (Test)');
    }
    saved.add(SavedFile(name, mime, target, await data.readAsBytes()));
  }

  @override
  Future<void> setClipboardText(String text) async => clipboardText = text;

  @override
  Future<void> setClipboardImage(File data, {required String mime}) async {
    clipboardImage = await data.readAsBytes();
    clipboardImageMime = mime;
  }

  @override
  Future<void> scheduleClipboardClear(Duration after) async => clipboardClears.add(after);

  @override
  Future<void> showNotice(Notice notice) async => notices.add(notice);

  @override
  Future<void> cancelNotice(String key) async => cancelled.add(key);

  @override
  Future<NetworkFacts> network() async => switch (networkThrows) {
    null => facts,
    final Object error => throw error,
  };

  /// [network] wirft dies (Plattform meldet Unlesbares bzw. Programmfehler).
  Object? networkThrows;

  @override
  Stream<void> get networkChanges => _networkChanges.stream;

  @override
  Future<void> applyBackground(BackgroundPlan plan) async => background.add(plan);

  @override
  Future<void> setShareTargets(List<ShareTarget> targets) async => shareTargets.add(targets);
}

/// Nachbau der ganzen Plattform für Tests der Ablaufsteuerung und der Oberfläche.
class FakePlatform extends FakePort implements AppPlatform {
  FakePlatform(this._dataDir, {this.kind = DevicePlatform.android});

  final Directory _dataDir;

  @override
  final DevicePlatform kind;

  @override
  final MemorySecretStore secrets = MemorySecretStore();

  /// Was die Auswahl-Dialoge und die Zwischenablage als Nächstes liefern.
  List<IncomingFile>? nextPickedFiles;
  PickedFolder? nextPickedFolder;
  Shared? clipboardContent;

  int left = 0;
  int notificationRequests = 0;
  int backgroundRequests = 0;
  bool isReady = false;
  Future<void> Function()? _backgroundSync;
  final StreamController<PlatformIntent> _intents = StreamController<PlatformIntent>.broadcast();

  /// Das System meldet eine Absicht (Teilen, Kachel, Tipp auf einen Hinweis).
  void emit(PlatformIntent intent) => _intents.add(intent);

  /// Das System stößt einen Hintergrund-Abruf an.
  Future<void> runBackgroundSync() => _backgroundSync!();

  @override
  Future<Directory> dataDir() async => _dataDir;

  @override
  Future<String> deviceName() async => 'Testgerät';

  @override
  Future<List<IncomingFile>?> pickFiles() async => nextPickedFiles;

  /// Startordner der letzten Ordnerauswahl.
  String? lastPickInitial;

  @override
  Future<PickedFolder?> pickFolder({String? initial}) async {
    lastPickInitial = initial;
    return nextPickedFolder;
  }

  @override
  Future<Shared?> readClipboard() async => clipboardContent;

  @override
  Future<void> requestNotifications() async => notificationRequests++;

  /// Zuletzt über den Teilen-Dialog geteilter Text.
  String? sharedText;

  @override
  Future<void> shareText(String text) async => sharedText = text;

  @override
  Future<void> leave() async => left++;

  /// So oft sollte das Fenster nach vorn geholt werden.
  int shown = 0;

  @override
  Future<void> showApp() async => shown++;

  @override
  Future<void> continueInBackground() async => backgroundRequests++;

  @override
  Stream<PlatformIntent> get intents => _intents.stream;

  @override
  void onBackgroundSync(Future<void> Function() run) => _backgroundSync = run;

  @override
  Future<void> ready() async => isReady = true;

  /// Antwort auf den nächsten Hotspot-Start; [hotspotFacts] = Netz danach (`null` = unverändert).
  HotspotStart nextHotspot = const HotspotDown(HotspotError.unsupported);
  NetworkFacts? hotspotFacts;
  int hotspotStops = 0;
  int wifiSettingsOpened = 0;

  @override
  Future<HotspotStart> startHotspot() async {
    final HotspotStart result = nextHotspot;
    if (result is HotspotUp && hotspotFacts != null) {
      changeNetwork(hotspotFacts!);
    }
    return result;
  }

  @override
  Future<void> stopHotspot() async => hotspotStops++;

  @override
  Future<void> openWifiSettings() async => wifiSettingsOpened++;

  /// Antwort auf [allowWifiName]; Anzahl der Aufrufe beider Wege.
  WifiPermission wifiPermission = WifiPermission.granted;
  int wifiNameAsked = 0;
  int locationSettingsOpened = 0;
  int permissionSettingsOpened = 0;

  @override
  Future<WifiPermission> allowWifiName() async {
    wifiNameAsked++;
    return wifiPermission;
  }

  @override
  Future<void> openPermissionSettings() async => permissionSettingsOpened++;

  @override
  Future<void> openLocationSettings() async => locationSettingsOpened++;

  String diagnosis = 'wlan1 up=false 10.170.4.1';

  @override
  Future<String> networkDiagnosis() async => diagnosis;
}
