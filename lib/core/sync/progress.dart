// WHAT: Fortschritt laufender Übertragungen (nur im Speicher) und was davon bleibt: Weg + Dauer.
// WHY: nicht auf Platte: Fortschritt ändert sich vielfach pro Sekunde; das Fortsetzen nach Abbruch hängt allein an den gespeicherten Chunks.  Gespeichert wird nur das Ergebnis (TransferRecord).

import 'dart:async';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';

/// Weg einer Übertragung, wie der Nutzer ihn sieht (PLAN D19).
enum TransferWay { wifi, tailnet, webdav }

TransferWay wayOfAddress(AddressKind kind) => switch (kind) {
  AddressKind.lan => TransferWay.wifi,
  AddressKind.tailnet => TransferWay.tailnet,
};

enum TransferDirection { send, receive }

/// Bytes, die für [manifest] über die Leitung gehen (Chunks samt Prüfanhang).
/// WHY verschlüsselte Länge: gezählt wird, was wirklich übertragen wird.
int sealedTotal(Manifest manifest) =>
    manifest.size + manifest.chunkCount * config.aeadOverheadBytes;

/// Verschlüsselte Länge von Chunk [index].
int sealedChunkLength(Manifest manifest, int index) =>
    manifest.plainChunkLength(index) + config.aeadOverheadBytes;

/// Arbeitsschritte, deren Zeit gemessen wird (Anzeige im Verlauf, Fehlersuche beim Tempo).
/// WHY kein Schritt „Netz": er ist der Rest der Dauer ([otherTime]); Senden und Antwort laufen
/// nacheinander, die Zeit der Gegenseite steckt deshalb mit darin.
enum TransferStage {
  /// Sender: Prüfsumme über die ganze Datei, vor der Übertragung (nicht Teil der Dauer).
  prepare,

  /// Sender: Chunk von der Platte lesen.
  read,

  /// Sender: Chunk verschlüsseln.
  encrypt,

  /// Empfänger: Chunk entschlüsseln.
  decrypt,

  /// Empfänger: Chunk auf die Platte schreiben.
  write,

  /// Empfänger: Stand (fertige Chunks) speichern.
  save,

  /// Empfänger: Prüfsumme über die ganze Datei am Ende.
  verify,
}

/// Führt [work] aus und rechnet die Zeit [stage] zu.
typedef StageTimer = Future<T> Function<T>(TransferStage stage, Future<T> Function() work);

/// Für Aufrufe ohne laufende Anzeige: nichts wird gemessen.
Future<T> untimed<T>(TransferStage stage, Future<T> Function() work) => work();

/// Ergebnis einer abgeschlossenen Übertragung: auf welchem Weg, wie lange, wofür die Zeit.
/// Dauer = letzter Versuch (nach Abbruch zählt nur der fortgesetzte Teil).
class TransferRecord {
  const TransferRecord({
    required this.way,
    required this.duration,
    this.stages = const <TransferStage, Duration>{},
  });

  factory TransferRecord.fromJson(Map<String, Object?> json) => TransferRecord(
    way: readEnum(json, 'way', TransferWay.values),
    duration: Duration(milliseconds: readField<int>(json, 'ms')),
    // WHY optional: Dateien vor der Zeitmessung haben keine Schritte.
    stages: <TransferStage, Duration>{
      for (final MapEntry<String, Object?> e
          in (readOptional<Map<String, Object?>>(json, 'stages') ?? const <String, Object?>{})
              .entries)
        _stageNamed(e.key): Duration(
          milliseconds: e.value is int ? e.value! as int : throw const FormatException('stages'),
        ),
    },
  );

  final TransferWay way;
  final Duration duration;
  final Map<TransferStage, Duration> stages;

  Map<String, Object?> toJson() => <String, Object?>{
    'way': way.name,
    'ms': duration.inMilliseconds,
    if (stages.isNotEmpty)
      'stages': <String, Object?>{
        for (final MapEntry<TransferStage, Duration> e in stages.entries)
          e.key.name: e.value.inMilliseconds,
      },
  };

  @override
  bool operator ==(Object other) =>
      other is TransferRecord &&
      other.way == way &&
      other.duration == duration &&
      _sameStages(other.stages, stages);

  @override
  int get hashCode => Object.hash(
    way,
    duration,
    Object.hashAllUnordered(
      stages.entries.map((MapEntry<TransferStage, Duration> e) => Object.hash(e.key, e.value)),
    ),
  );
}

TransferStage _stageNamed(String name) => TransferStage.values.firstWhere(
  (TransferStage s) => s.name == name,
  orElse: () => throw FormatException('stages: unbekannter Schritt $name'),
);

bool _sameStages(Map<TransferStage, Duration> a, Map<TransferStage, Duration> b) =>
    a.length == b.length &&
    a.entries.every((MapEntry<TransferStage, Duration> e) => b[e.key] == e.value);

/// Rest der Dauer, den kein Schritt erklärt: Netz, Warten auf die Gegenseite, Verbindungsaufbau.
/// [TransferStage.prepare] liegt vor der Dauer und zählt nicht.  Nie negativ.
Duration otherTime(TransferRecord r) {
  final Duration measured = r.stages.entries
      .where((MapEntry<TransferStage, Duration> e) => e.key != TransferStage.prepare)
      .fold(Duration.zero, (Duration a, MapEntry<TransferStage, Duration> e) => a + e.value);
  final Duration rest = r.duration - measured;
  return rest.isNegative ? Duration.zero : rest;
}

/// Zeitaufteilung in fester Reihenfolge, am Ende der Rest (`null`, [otherTime]).
/// Leer, wenn nichts gemessen wurde (ältere Einträge).
List<(TransferStage?, Duration)> stageBreakdown(TransferRecord r) => r.stages.isEmpty
    ? const <(TransferStage?, Duration)>[]
    : <(TransferStage?, Duration)>[
        for (final TransferStage stage in TransferStage.values)
          if (r.stages[stage] case final Duration d) (stage, d),
        (null, otherTime(r)),
      ];

/// Schritt des Direktwegs (PROTOCOL §6), bei dem ein Versuch endete.
enum DirectStep { hello, manifest, state, chunk, commit }

/// Warum ein Versuch auf dem Direktweg endete.
enum DirectProblem {
  /// `hello` ohne gültige Antwort (Gerät dort nicht erreichbar oder nicht dieses Gerät).
  noAnswer,

  /// Empfänger nimmt dieses Element direkt nicht an (PLAN D11) → WebDAV.
  refused,

  /// Keine Antwort in der Frist.
  timeout,

  /// Verbindung kam nicht zustande oder brach ab.
  connection,

  /// Unerwarteter HTTP-Status.
  status,

  /// Antwort unlesbar.
  unreadable,

  /// Antwort größer als erlaubt.
  tooLarge,

  /// Adresse nicht privat (PLAN D26).
  notPrivate,
}

/// Ende eines Versuchs auf dem Direktweg: wo und warum.  [chunk] nur bei [DirectStep.chunk],
/// [status] nur bei [DirectProblem.status].
class DirectFault {
  const DirectFault({required this.step, required this.problem, this.chunk, this.status});

  factory DirectFault.fromJson(Map<String, Object?> json) => DirectFault(
    step: readEnum(json, 'step', DirectStep.values),
    problem: readEnum(json, 'problem', DirectProblem.values),
    chunk: readOptional<int>(json, 'chunk'),
    status: readOptional<int>(json, 'status'),
  );

  final DirectStep step;
  final DirectProblem problem;
  final int? chunk;
  final int? status;

  Map<String, Object?> toJson() => <String, Object?>{
    'step': step.name,
    'problem': problem.name,
    if (chunk case final int c) 'chunk': c,
    if (status case final int s) 'status': s,
  };

  @override
  bool operator ==(Object other) =>
      other is DirectFault &&
      other.step == step &&
      other.problem == problem &&
      other.chunk == chunk &&
      other.status == status;

  @override
  int get hashCode => Object.hash(step, problem, chunk, status);

  @override
  String toString() =>
      '${problem.name} bei ${step.name}${chunk == null ? '' : ' $chunk'}'
      '${status == null ? '' : ' ($status)'}';
}

/// Ein Weg, der für ein Element nicht geklappt hat, und warum (Verlauf, Fehlersuche).
class WayFailure {
  const WayFailure({required this.deviceId, required this.way, required this.fault});

  factory WayFailure.fromJson(Map<String, Object?> json) => WayFailure(
    deviceId: checkId(readField<String>(json, 'device'), 'device'),
    way: readEnum(json, 'way', TransferWay.values),
    fault: DirectFault.fromJson(readField<Map<String, Object?>>(json, 'fault')),
  );

  final String deviceId;
  final TransferWay way;
  final DirectFault fault;

  Map<String, Object?> toJson() => <String, Object?>{
    'device': deviceId,
    'way': way.name,
    'fault': fault.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is WayFailure && other.deviceId == deviceId && other.way == way && other.fault == fault;

  @override
  int get hashCode => Object.hash(deviceId, way, fault);
}

/// Liest die Liste `wayFailures`; fehlt sie (ältere Dateien), ist sie leer.
List<WayFailure> readWayFailures(Map<String, Object?> json) =>
    (readOptional<List<Object?>>(json, 'wayFailures') ?? const <Object?>[])
        .map(
          (Object? e) => WayFailure.fromJson(
            e is Map<String, Object?> ? e : throw const FormatException('wayFailures: kein Objekt'),
          ),
        )
        .toList();

List<Object?> wayFailuresToJson(List<WayFailure> failures) =>
    failures.map((WayFailure f) => f.toJson()).toList();

/// Hängt [failure] an; behält nur die letzten [config.wayFailuresKept].
/// WHY Grenze: ein Gerät, das stundenlang nicht erreichbar ist, würde sonst die Datei füllen.
List<WayFailure> addWayFailure(List<WayFailure> list, WayFailure failure) {
  final List<WayFailure> all = <WayFailure>[...list, failure];
  return all.sublist((all.length - config.wayFailuresKept).clamp(0, all.length));
}

/// Liest `{Gerät: TransferRecord}`; fehlt das Feld (ältere Dateien), ist sie leer.
Map<String, TransferRecord> readTransfers(Map<String, Object?> json) => <String, TransferRecord>{
  for (final MapEntry<String, Object?> e
      in (readOptional<Map<String, Object?>>(json, 'transfers') ?? const <String, Object?>{})
          .entries)
    checkId(e.key, 'transfers'): TransferRecord.fromJson(
      e.value is Map<String, Object?>
          ? e.value! as Map<String, Object?>
          : throw const FormatException('transfers: kein Objekt'),
    ),
};

Map<String, Object?> transfersToJson(Map<String, TransferRecord> transfers) => <String, Object?>{
  for (final MapEntry<String, TransferRecord> e in transfers.entries) e.key: e.value.toJson(),
};

/// Ein Messpunkt für die aktuelle Geschwindigkeit: bis [at] waren [done] Bytes übertragen.
typedef RateSample = ({DateTime at, int done});

/// Hängt [sample] an und behält nur das Fenster [config.liveRateWindow].
/// WHY höchstens ein Punkt je [config.progressRefresh]: sonst je 64-KB-Paket einer.
List<RateSample> pushRateSample(List<RateSample> recent, RateSample sample) {
  if (recent.isNotEmpty && sample.at.difference(recent.last.at) < config.progressRefresh) {
    return recent;
  }
  final DateTime cutoff = sample.at.subtract(config.liveRateWindow);
  return <RateSample>[...recent.where((RateSample r) => !r.at.isBefore(cutoff)), sample];
}

/// Bytes je Sekunde über die Messpunkte; `null`, solange sie weniger als
/// [config.liveRateMinSpan] umfassen.
double? rateOf(List<RateSample> recent) {
  if (recent.length < 2) {
    return null;
  }
  final Duration span = recent.last.at.difference(recent.first.at);
  if (span < config.liveRateMinSpan) {
    return null;
  }
  return (recent.last.done - recent.first.done) * 1000000 / span.inMicroseconds;
}

/// Stand einer laufenden Übertragung (unveränderlich; jede Änderung ersetzt ihn).
class LiveTransfer {
  const LiveTransfer({
    required this.itemId,
    required this.direction,
    required this.way,
    required this.done,
    required this.total,
    required this.startedAt,
    this.recent = const <RateSample>[],
  });

  final String itemId;
  final TransferDirection direction;
  final TransferWay way;
  final int done;
  final int total;
  final DateTime startedAt;

  /// Messpunkte der letzten Sekunden (s. [pushRateSample]).
  final List<RateSample> recent;

  /// Aktuelle Geschwindigkeit in Bytes je Sekunde; `null` = noch zu wenig gemessen.
  double? get bytesPerSecond => rateOf(recent);

  /// 0…1.  Ein leeres Element gilt als fertig.
  double get fraction => total <= 0 ? 1 : (done / total).clamp(0, 1).toDouble();
}

/// Ein laufender Versuch.  Genau einer von [end] oder [abort] beendet ihn.
class TransferTicket {
  TransferTicket._(this._monitor, this._serial, this.itemId, Map<TransferStage, Duration> stages)
    : _stages = <TransferStage, Duration>{...stages};

  final TransferMonitor _monitor;
  final int _serial;
  final String itemId;
  final Map<TransferStage, Duration> _stages;

  /// [StageTimer] dieses Versuchs: rechnet die Zeit von [work] dem Schritt [stage] zu.
  Future<T> time<T>(TransferStage stage, Future<T> Function() work) async {
    final DateTime start = _monitor.clock();
    try {
      return await work();
    } finally {
      _stages[stage] = (_stages[stage] ?? Duration.zero) + _monitor.clock().difference(start);
    }
  }

  /// [bytes] weitere Bytes sind übertragen (oder lagen schon beim Empfänger).
  void add(int bytes) => _monitor._add(this, bytes);

  /// Fertig → Weg und Dauer seit dem Start.
  TransferRecord end() => _monitor._end(this);

  /// Abgebrochen; der nächste Weg beginnt einen neuen Versuch.
  void abort() => _monitor._abort(this);
}

/// Sammelt laufende Übertragungen.  Sender und Empfänger (WebDAV wie Direktweg) melden hier.
/// [changes] feuert bei Start/Ende sofort, bei Fortschritt höchstens alle
/// [config.progressRefresh] (WHY: ein Neuzeichnen je 64-KB-Paket wäre unnötige Last).
class TransferMonitor {
  TransferMonitor({this.clock = systemClock});

  final Clock clock;
  final Map<String, LiveTransfer> _live = <String, LiveTransfer>{};
  final Map<String, int> _serials = <String, int>{};
  final StreamController<void> _changes = StreamController<void>.broadcast();
  int _nextSerial = 0;
  Timer? _pending;

  Stream<void> get changes => _changes.stream;

  /// Laufende Übertragungen je Element.
  Map<String, LiveTransfer> get live => Map<String, LiveTransfer>.unmodifiable(_live);

  /// Startet einen Versuch.  [alreadyDone] = Bytes, die schon beim Empfänger liegen (Fortsetzen).
  /// [stages] = schon vorher gemessene Schritte (Vorbereiten).
  /// Ein neuer Versuch für dasselbe Element ersetzt einen alten.
  TransferTicket begin({
    required String itemId,
    required TransferDirection direction,
    required TransferWay way,
    required int total,
    int alreadyDone = 0,
    Map<TransferStage, Duration> stages = const <TransferStage, Duration>{},
  }) {
    final int serial = _nextSerial++;
    _serials[itemId] = serial;
    _live[itemId] = LiveTransfer(
      itemId: itemId,
      direction: direction,
      way: way,
      done: alreadyDone,
      total: total,
      startedAt: clock(),
      recent: <RateSample>[(at: clock(), done: alreadyDone)],
    );
    _emitNow();
    return TransferTicket._(this, serial, itemId, stages);
  }

  bool _current(TransferTicket t) => _serials[t.itemId] == t._serial;

  void _add(TransferTicket t, int bytes) {
    final LiveTransfer? old = _live[t.itemId];
    if (old == null || !_current(t)) {
      return;
    }
    final int done = old.done + bytes;
    _live[t.itemId] = LiveTransfer(
      itemId: old.itemId,
      direction: old.direction,
      way: old.way,
      done: done,
      total: old.total,
      startedAt: old.startedAt,
      recent: pushRateSample(old.recent, (at: clock(), done: done)),
    );
    _pending ??= Timer(config.progressRefresh, _emitNow);
  }

  TransferRecord _end(TransferTicket t) {
    final LiveTransfer live =
        _live[t.itemId] ?? (throw StateError('Übertragung ${t.itemId} läuft nicht'));
    final TransferRecord record = TransferRecord(
      way: live.way,
      duration: clock().difference(live.startedAt),
      stages: Map<TransferStage, Duration>.unmodifiable(t._stages),
    );
    _abort(t);
    return record;
  }

  void _abort(TransferTicket t) {
    if (!_current(t)) {
      return;
    }
    _serials.remove(t.itemId);
    _live.remove(t.itemId);
    _emitNow();
  }

  void _emitNow() {
    _pending?.cancel();
    _pending = null;
    if (!_changes.isClosed) {
      _changes.add(null);
    }
  }

  Future<void> dispose() async {
    _pending?.cancel();
    await _changes.close();
  }
}
