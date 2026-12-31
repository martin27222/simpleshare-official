// WHAT: „Mit Person in der Nähe teilen" (PLAN D42): Seite im aktuellen WLAN anbieten (Weg 1), sonst bzw. auf Wunsch über den eigenen App-Hotspot (Weg 2); Ergebnis speichern, alles wieder schließen.
// WHY: eigener Ablauf neben dem Knoten: nichts davon berührt Gruppe, Outbox oder Sync; der Bildschirm besitzt die Sitzung und beendet sie beim Schließen.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/browser/announcement.dart';
import 'package:simpleshare/core/browser/browser_server.dart';
import 'package:simpleshare/core/browser/net_path.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/log.dart';

const String _tag = 'exchange';

// --- Reine Regeln ---

/// Dateien über der Grenze für Browser (D42 N6): Namen; leer = alles passt.
List<String> tooLargeForBrowser(List<OfferedFile> files, int maxBytes) =>
    files.where((OfferedFile f) => f.size > maxBytes).map((OfferedFile f) => f.name).toList();

/// Typen, die als Bild/Video erkannt werden; alles andere ist eine Datei.
/// WHY nur aus der Endung: die Angabe eines Fremden entschiede sonst, ob etwas in die Galerie geht.
const Map<String, String> _mediaTypes = <String, String>{
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'mp4': 'video/mp4',
  'm4v': 'video/x-m4v',
  'mov': 'video/quicktime',
  'webm': 'video/webm',
};

String browserMime(String name) {
  final int dot = name.lastIndexOf('.');
  final String ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return _mediaTypes[ext] ?? unknownMime;
}

/// Speicherort wie beim normalen Empfang; „Immer fragen" → Downloads.
/// WHY: der Nutzer steht ohnehin vor dem Bildschirm und hat eben „Annehmen" getippt.
SaveTarget browserSaveTarget(String mime, AppSettings settings) {
  final bool media = mime.startsWith('image/') || mime.startsWith('video/');
  return switch (media ? settings.mediaPlace : settings.filePlace) {
    SavePlace.gallery => const SaveToGallery(),
    SavePlace.ask || SavePlace.downloads => const SaveToDownloads(),
    SavePlace.folder => SaveToFolder(
      settings.targetFolder ?? (throw StateError('Eigener Ordner fehlt')),
    ),
  };
}

/// Inhalt des WLAN-QR-Codes nach dem verbreiteten Format (ZXing „WIFI:").
String wifiQr({required String ssid, required String passphrase}) {
  String esc(String v) => v.replaceAllMapped(RegExp(r'[\\;,:"]'), (Match m) => '\\${m[0]}');
  return 'WIFI:T:WPA;S:${esc(ssid)};P:${esc(passphrase)};;';
}

/// Seite für den Browser aus den Assets (`assets/browser/`).
Future<BrowserPage> loadBrowserPage() async => BrowserPage(
  html: await rootBundle.loadString('assets/browser/index.html'),
  script: await rootBundle.loadString('assets/browser/app.js'),
  wire: await rootBundle.loadString('assets/browser/wire.js'),
  cipher: await rootBundle.loadString('assets/browser/noble-aes.js'),
  style: await rootBundle.loadString('assets/browser/app.css'),
);

// --- Zustand ---

sealed class ExchangeMode {
  const ExchangeMode();
}

/// Von der Person in der Nähe empfangen.
final class ReceiveMode extends ExchangeMode {
  const ReceiveMode();
}

/// An die Person in der Nähe senden.
final class SendMode extends ExchangeMode {
  const SendMode({required this.files, required this.text});

  final List<OfferedFile> files;
  final String? text;
}

enum ExchangeFailure {
  unsupported,
  permissionDenied,
  incompatibleMode,
  noChannel,
  tetheringDisallowed,
  generic,
  noAddress,
  hotspotLost,

  /// WLAN der Sitzung ist weg (Netzwechsel); Angebot: Hotspot.
  wifiLost,

  /// Eine Datei liegt über der Grenze für Browser; Hinweis: „Link für andere".
  tooLarge,
  saveFailed,
}

sealed class ExchangeState {
  const ExchangeState();
}

final class ExchangeStarting extends ExchangeState {
  const ExchangeStarting();
}

final class ExchangeFailed extends ExchangeState {
  const ExchangeFailed(this.reason, {this.detail = ''});

  final ExchangeFailure reason;

  /// Netz-Befund des Geräts (nur bei [ExchangeFailure.noAddress]), sonst leer.
  final String detail;
}

/// Name und Passwort des App-Hotspots (Weg 2).
class HotspotCredentials {
  const HotspotCredentials({required this.ssid, required this.passphrase});

  final String ssid;
  final String passphrase;
}

/// Seite ist offen.  [hotspot] = Weg 2 (sonst WLAN).  [asking] = Rückfrage wartet auf
/// [BrowserExchange.answer].
final class ExchangeOpen extends ExchangeState {
  const ExchangeOpen({
    required this.url,
    required this.hotspot,
    required this.bytes,
    required this.total,
    required this.asking,
  });

  /// Mit Schlüssel im Fragment: Inhalt des QR-Codes und des Links.
  final Uri url;
  final HotspotCredentials? hotspot;
  final int bytes;
  final int total;
  final Announcement? asking;

  NetWay get way => hotspot == null ? NetWay.wifi : NetWay.hotspot;

  ExchangeOpen copyWith({int? bytes, int? total, Announcement? Function()? asking}) => ExchangeOpen(
    url: url,
    hotspot: hotspot,
    bytes: bytes ?? this.bytes,
    total: total ?? this.total,
    asking: asking == null ? this.asking : asking(),
  );
}

sealed class ExchangeResult {
  const ExchangeResult();
}

final class ExchangeReceived extends ExchangeResult {
  const ExchangeReceived({required this.fileCount, required this.text, required this.sender});

  final int fileCount;
  final String? text;

  /// Unbestätigt (B6).
  final String? sender;
}

final class ExchangeDelivered extends ExchangeResult {
  const ExchangeDelivered();
}

final class ExchangeDeclined extends ExchangeResult {
  const ExchangeDeclined();
}

final class ExchangeIdle extends ExchangeResult {
  const ExchangeIdle();
}

final class ExchangeFinished extends ExchangeState {
  const ExchangeFinished(this.result);

  final ExchangeResult result;
}

// --- Ablauf ---

class BrowserExchange extends ChangeNotifier {
  BrowserExchange({
    required this.platform,
    required this.policy,
    required this.page,
    required this.settings,
    required this.mode,
    this.addressWait = config.hotspotAddressWait,
  });

  final AppPlatform platform;
  final PeerPolicy policy;
  final BrowserPage page;
  final AppSettings settings;
  final ExchangeMode mode;
  final Duration addressWait;

  final Completer<void> _ended = Completer<void>();
  ExchangeState _state = const ExchangeStarting();
  BrowserServer? _server;
  StreamSubscription<void>? _watch;
  Completer<bool>? _decision;
  bool _hotspotOn = false;
  bool _stopped = false;
  bool _linkCopied = false;
  NetWay _way = NetWay.wifi;
  Directory? _inbox;

  /// Läuft, während ein Ergebnis gespeichert wird; [stop] wartet darauf statt aufzuräumen.
  Future<void>? _finishing;

  ExchangeState get state => _state;

  /// Erfüllt, sobald die Sitzung endgültig vorbei ist (Ergebnis oder [stop]) und Server und
  /// Hotspot zu sind.  Ein Fehlschlag allein beendet sie nicht: [retry] ist noch möglich.
  Future<void> get ended => _ended.future;

  void _set(ExchangeState next) {
    _state = next;
    notifyListeners();
  }

  /// Weg 1 (WLAN), ohne passendes Netz gleich Weg 2 (Hotspot).
  Future<void> start() => _guarded(() async {
    if (mode case SendMode(:final List<OfferedFile> files)
        when tooLargeForBrowser(files, settings.browserSendMaxBytes).isNotEmpty) {
      await _fail(ExchangeFailure.tooLarge);
      return;
    }
    final NetworkFacts facts = await platform.network();
    final NetPath? wifi = wifiPath(facts.interfaces, policy);
    if (wifi == null) {
      Log.d(_tag, 'Kein WLAN → Hotspot');
      await _startHotspot(facts);
    } else {
      await _open(wifi, null);
    }
  });

  /// „Nicht im selben WLAN? Hotspot öffnen": Sitzung im WLAN zu, neue über den Hotspot.
  Future<void> useHotspot() => _guarded(() async {
    if (_stopped || _ended.isCompleted || (_way == NetWay.hotspot && _state is! ExchangeFailed)) {
      return;
    }
    await _closeServer();
    _set(const ExchangeStarting());
    await _startHotspot(await platform.network());
  });

  /// Nach einem Fehlschlag (z. B. WLAN inzwischen aus, H6) auf demselben Weg neu starten.
  Future<void> retry() async {
    if (_state is! ExchangeFailed || _stopped || _ended.isCompleted) {
      return;
    }
    _set(const ExchangeStarting());
    switch (_way) {
      case NetWay.wifi:
        await start();
      case NetWay.hotspot:
        await _guarded(() async => _startHotspot(await platform.network()));
    }
  }

  /// Link in die Zwischenablage (als sensibel markiert); wird beim Sitzungsende geleert (N3).
  Future<void> copyLink() async {
    if (_state case ExchangeOpen(:final Uri url)) {
      await platform.setClipboardText(url.toString());
      _linkCopied = true;
    }
  }

  /// Link über den Teilen-Dialog des Systems (N3).
  Future<void> shareLink() async {
    if (_state case ExchangeOpen(:final Uri url)) {
      await platform.shareText(url.toString());
    }
  }

  /// Antwort auf die Rückfrage.
  void answer({required bool yes}) {
    final Completer<bool>? decision = _decision;
    _decision = null;
    decision?.complete(yes);
    if (_state case final ExchangeOpen open) {
      _set(open.copyWith(asking: () => null));
    }
  }

  /// Bildschirm zu: alles schließen.
  Future<void> stop() async {
    _stopped = true;
    _decision?.complete(false);
    _decision = null;
    final Future<void>? finishing = _finishing;
    if (finishing != null) {
      // WHY: der Eingangsordner wird gerade gespeichert; der Abschluss räumt danach selbst auf.
      await finishing;
      return;
    }
    await _closeServer();
    await _release();
    await _complete();
  }

  Future<void> _guarded(Future<void> Function() run) async {
    try {
      await run();
    } on Object catch (e) {
      Log.d(_tag, 'Start gescheitert: $e');
      await _fail(ExchangeFailure.generic);
    }
  }

  Future<void> _startHotspot(NetworkFacts before) async {
    _way = NetWay.hotspot;
    final HotspotStart started = await platform.startHotspot();
    if (started is HotspotUp) {
      _hotspotOn = true;
    }
    if (_stopped) {
      await _release();
      return;
    }
    switch (started) {
      case HotspotDown(:final HotspotError error):
        await _fail(ExchangeFailure.values.byName(error.name));
        return;
      case HotspotUp():
    }
    final NetPath? path = await _awaitHotspot(before);
    if (_stopped) {
      await _release();
      return;
    }
    if (path == null) {
      final String detail = await platform.networkDiagnosis();
      Log.d(_tag, 'Keine Adresse: $detail');
      await _fail(ExchangeFailure.noAddress, detail: detail);
      return;
    }
    await _open(path, HotspotCredentials(ssid: started.ssid, passphrase: started.passphrase));
  }

  Future<void> _open(NetPath path, HotspotCredentials? hotspot) async {
    _way = path.way;
    final BrowserServer server = await BrowserServer.start(
      path: path,
      offer: await _offer(),
      page: page,
      policy: policy,
      onProgress: _onProgress,
    );
    _server = server;
    if (_stopped) {
      // Bildschirm wurde während des Starts geschlossen.
      await _closeServer();
      await _release();
      return;
    }
    _watch = platform.networkChanges.listen((_) => _checkPath(server));
    _set(ExchangeOpen(url: server.url, hotspot: hotspot, bytes: 0, total: 0, asking: null));
    unawaited(server.outcome.then((BrowserOutcome o) => _onOutcome(server, o)));
  }

  /// Server zu, ohne die Sitzung zu beenden.  WHY zuerst abmelden: dessen Ergebnis „gestoppt"
  /// gehört dann zu keinem laufenden Weg mehr und wird übergangen.
  Future<void> _closeServer() async {
    final BrowserServer? server = _server;
    _server = null;
    await _watch?.cancel();
    _watch = null;
    await server?.stop();
  }

  Future<NetPath?> _awaitHotspot(NetworkFacts before) async {
    final DateTime end = DateTime.now().add(addressWait);
    while (!_stopped) {
      final NetPath? found = appHotspotPath(
        before.interfaces,
        (await platform.network()).interfaces,
        policy,
      );
      if (found != null || DateTime.now().isAfter(end)) {
        return found;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  /// Netz gewechselt: ist der Weg der Sitzung noch da?  Sonst Sitzung zu, Meldung, Angebot Weg 2.
  Future<void> _checkPath(BrowserServer server) async {
    final NetworkFacts now = await platform.network();
    if (_server != server || pathStillUp(server.path, now.interfaces) || _state is! ExchangeOpen) {
      return;
    }
    Log.d(_tag, 'Weg weg: ${server.path.way.name}');
    await _closeServer();
    await _release();
    _set(
      ExchangeFailed(switch (server.path.way) {
        NetWay.wifi => ExchangeFailure.wifiLost,
        NetWay.hotspot => ExchangeFailure.hotspotLost,
      }),
    );
  }

  Future<BrowserOffer> _offer() async {
    switch (mode) {
      case SendMode(:final List<OfferedFile> files, :final String? text):
        return SendOffer(files: files, text: text);
      case ReceiveMode():
        // WHY ein Ordner je Sitzung: ein später Chunk einer ersetzten Sitzung (z. B. „Hotspot
        // öffnen" mitten im Empfang) landet nie bei der neuen.  Alte Reste löscht der Neustart.
        final Directory root = Directory(p.join((await platform.dataDir()).path, 'browser_in'));
        final Directory old = _inbox ?? root;
        if (await old.exists()) {
          await old.delete(recursive: true);
        }
        final Directory inbox = Directory(p.join(root.path, randomId()));
        _inbox = await inbox.create(recursive: true);
        return ReceiveOffer(
          limits: AnnounceLimits(
            maxBytes: settings.directMaxBytes,
            maxFiles: config.browserMaxFiles,
            maxTextBytes: config.browserTextMaxBytes,
          ),
          dir: inbox,
          decide: _ask,
        );
    }
  }

  Future<bool> _ask(Announcement announcement) {
    final Completer<bool> decision = Completer<bool>();
    _decision = decision;
    if (_state case final ExchangeOpen open) {
      _set(open.copyWith(asking: () => announcement, total: announcement.totalBytes));
    }
    return decision.future;
  }

  void _onProgress(int bytes, int total) {
    if (_state case final ExchangeOpen open) {
      _set(open.copyWith(bytes: bytes, total: total));
    }
  }

  Future<void> _onOutcome(BrowserServer server, BrowserOutcome outcome) async {
    // WHY: ein abgelöster Server (Wegwechsel, Netz weg, Bildschirm zu) hat nichts mehr zu melden.
    if (_server != server) {
      return;
    }
    _server = null;
    final Future<void> finishing = _conclude(outcome);
    _finishing = finishing;
    await finishing;
  }

  Future<void> _conclude(BrowserOutcome outcome) async {
    try {
      final ExchangeResult? result = switch (outcome) {
        Received() => await _save(outcome),
        Delivered() => const ExchangeDelivered(),
        Declined() => const ExchangeDeclined(),
        IdleTimeout() => const ExchangeIdle(),
        Stopped() => null,
      };
      if (result != null && _state is ExchangeOpen) {
        _set(ExchangeFinished(result));
      }
    } on Object catch (e) {
      Log.d(_tag, 'Speichern gescheitert: $e');
      _set(const ExchangeFailed(ExchangeFailure.saveFailed));
    } finally {
      await _release();
      await _complete();
    }
  }

  Future<ExchangeResult> _save(Received received) async {
    for (final ReceivedFile file in received.files) {
      final String mime = browserMime(file.name);
      await platform.saveFile(
        File(file.path),
        name: file.name,
        mime: mime,
        target: browserSaveTarget(mime, settings),
      );
    }
    return ExchangeReceived(
      fileCount: received.files.length,
      text: received.text,
      sender: received.sender,
    );
  }

  Future<void> _fail(ExchangeFailure reason, {String detail = ''}) async {
    _set(ExchangeFailed(reason, detail: detail));
    await _release();
  }

  /// Sitzung endgültig vorbei.  Ein kopierter Link wird aus der Zwischenablage entfernt (N3).
  /// WHY ohne Prüfung: Android darf im Hintergrund nicht lesen (wie D29); wurde inzwischen etwas
  /// anderes kopiert, ist auch das weg.
  Future<void> _complete() async {
    if (_ended.isCompleted) {
      return;
    }
    _ended.complete();
    if (_linkCopied) {
      _linkCopied = false;
      await platform.scheduleClipboardClear(Duration.zero);
    }
  }

  /// Hotspot aus, Eingangsordner weg.  Mehrfach aufrufbar.
  Future<void> _release() async {
    await _watch?.cancel();
    _watch = null;
    if (_hotspotOn) {
      _hotspotOn = false;
      await platform.stopHotspot();
    }
    final Directory? inbox = _inbox;
    _inbox = null;
    if (inbox != null && await inbox.exists()) {
      await inbox.delete(recursive: true);
    }
  }
}
