// WHAT: SHA-256 über eine Folge von Chunks in einem eigenen Isolate (Nebenrechner von Dart).
// WHY: im Haupt-Isolate lag die Prüfsumme in der Kette jedes Chunks (gemessen: 2,2 s von 13 s bei 260 MB); hier läuft sie, während der Empfänger schon den nächsten Chunk annimmt.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:simpleshare/core/config.dart' as config;

/// Eine laufende Prüfsumme.  Reihenfolge der [add]-Aufrufe = Reihenfolge im Hash.
class HashWorker {
  HashWorker._(this._isolate, this._toWorker, this._fromWorker, this._replies);

  final Isolate _isolate;
  final SendPort _toWorker;
  final ReceivePort _fromWorker;
  final StreamIterator<Object?> _replies;
  int _pending = 0;
  bool _closed = false;

  static Future<HashWorker> start() async {
    final ReceivePort fromWorker = ReceivePort();
    // WHY onExit: stirbt der Isolate, kommt `null` statt einer Quittung → Fehler statt Hängen.
    final Isolate isolate = await Isolate.spawn(
      _run,
      fromWorker.sendPort,
      onExit: fromWorker.sendPort,
    );
    final StreamIterator<Object?> replies = StreamIterator<Object?>(fromWorker);
    if (!await replies.moveNext()) {
      throw StateError('Hash-Isolate ohne Antwort');
    }
    final SendPort toWorker = replies.current! as SendPort;
    return HashWorker._(isolate, toWorker, fromWorker, replies);
  }

  /// Reiht [bytes] ein.  Wartet nur, wenn schon [config.hashQueueChunks] Chunks anstehen.
  /// WHY Grenze: ist das Netz schneller als SHA-256, wüchse die Schlange sonst im Speicher.
  Future<void> add(Uint8List bytes) async {
    _checkOpen();
    while (_pending >= config.hashQueueChunks) {
      await _awaitReply<int>();
      _pending--;
    }
    _toWorker.send(TransferableTypedData.fromList(<TypedData>[bytes]));
    _pending++;
  }

  /// Ergebnis über alles bisher Eingereihte; beendet den Worker.
  Future<Uint8List> close() async {
    _checkOpen();
    _toWorker.send(null);
    while (_pending > 0) {
      await _awaitReply<int>();
      _pending--;
    }
    final Uint8List digest = await _awaitReply<Uint8List>();
    kill();
    return digest;
  }

  /// Verwirft die Prüfsumme (Abbruch, Lücke); wirkungslos, wenn schon beendet.
  void kill() {
    if (_closed) {
      return;
    }
    _closed = true;
    _fromWorker.close();
    _isolate.kill(priority: Isolate.immediate);
  }

  void _checkOpen() {
    if (_closed) {
      throw StateError('HashWorker schon beendet');
    }
  }

  Future<T> _awaitReply<T>() async {
    if (!await _replies.moveNext()) {
      throw StateError('Hash-Isolate beendet');
    }
    return switch (_replies.current) {
      final T reply => reply,
      _ => throw StateError('Hash-Isolate unerwartet beendet'),
    };
  }
}

class _DigestSink implements Sink<hash.Digest> {
  hash.Digest? value;

  @override
  void add(hash.Digest data) => value = data;

  @override
  void close() {}
}

/// Im Isolate: je Chunk eine Quittung (`int`), am Ende (Nachricht `null`) das Ergebnis.
void _run(SendPort toMain) {
  final ReceivePort inbox = ReceivePort();
  toMain.send(inbox.sendPort);
  final _DigestSink digest = _DigestSink();
  final ByteConversionSink input = hash.sha256.startChunkedConversion(digest);
  inbox.listen((Object? message) {
    switch (message) {
      case final TransferableTypedData data:
        input.add(data.materialize().asUint8List());
        toMain.send(0);
      case null:
        input.close();
        toMain.send(
          Uint8List.fromList((digest.value ?? (throw StateError('SHA-256 ohne Ergebnis'))).bytes),
        );
        inbox.close();
      default:
        throw StateError('Unerwartete Nachricht an Hash-Isolate');
    }
  });
}
