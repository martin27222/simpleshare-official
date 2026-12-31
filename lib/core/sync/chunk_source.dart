// WHAT: Liest die Quelldatei eines ausgehenden Elements chunkweise und verschlüsselt sie.
// WHY: ein Modul: WebDAV-Upload und Direktweg senden dieselben Bytes (PLAN D20) aus derselben Stelle.

import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/sync/progress.dart';

class ChunkSource {
  ChunkSource._(this._manifest, this._file);

  final Manifest _manifest;
  final RandomAccessFile _file;

  /// Der nächste Chunk, der schon gelesen und verschlüsselt wird, während der aktuelle unterwegs
  /// ist.  WHY: Lesen und Verschlüsseln (Android/macOS: Krypto des Systems, läuft neben Dart)
  /// kosten sonst je Chunk Zeit, in der das Netz stillsteht (gemessen: 4 s von 20 s bei 260 MB).
  ({int index, Future<Uint8List> sealed})? _ahead;

  /// `null`, wenn die Quelldatei fehlt oder nicht mehr zum Manifest passt.
  static Future<ChunkSource?> open(File payload, Manifest manifest) async {
    if (!await payload.exists() || await payload.length() != manifest.size) {
      return null;
    }
    return ChunkSource._(manifest, await payload.open());
  }

  /// `chunk-<index>.bin` (PROTOCOL §3).  Für ein Element immer dieselben Bytes.
  /// Danach beginnt schon `index + 1` (Aufrufer fragen fast immer der Reihe nach; fragt einer
  /// anders, ist nur diese Vorarbeit umsonst).
  /// [time] misst Lesen und Verschlüsseln getrennt – auch die Vorarbeit, die parallel zum
  /// Senden läuft; die Schritte können sich deshalb mit dem Rest der Dauer überschneiden.
  Future<Uint8List> sealed(int index, StageTimer time) async {
    final ({int index, Future<Uint8List> sealed})? ahead = _ahead;
    _ahead = null;
    final Uint8List result;
    if (ahead != null && ahead.index == index) {
      result = await ahead.sealed;
    } else {
      // WHY erst abwarten: eine Datei verträgt nur einen Zugriff zur Zeit.
      await _settled(ahead);
      result = await _seal(index, time);
    }
    final int next = index + 1;
    if (next < _manifest.chunkCount) {
      final Future<Uint8List> sealed = _seal(next, time);
      // WHY: holt niemand den Chunk ab (Abbruch, Fehler), darf sein Fehler nicht unbehandelt
      // bleiben.  Wer ihn abholt, bekommt den Fehler trotzdem.
      sealed.ignore();
      _ahead = (index: next, sealed: sealed);
    }
    return result;
  }

  Future<Uint8List> _seal(int index, StageTimer time) async {
    final int length = _manifest.plainChunkLength(index);
    final Uint8List plain = await time(TransferStage.read, () async {
      await _file.setPosition(index * _manifest.chunkSize);
      return _file.read(length);
    });
    if (plain.length != length) {
      throw const FileSystemException('Quelldatei kürzer als erwartet');
    }
    return time(
      TransferStage.encrypt,
      () => sealChunk(
        dek: _manifest.dek,
        itemId: _manifest.itemId,
        index: index,
        isLast: index == _manifest.chunkCount - 1,
        plaintext: plain,
      ),
    );
  }

  static Future<void> _settled(({int index, Future<Uint8List> sealed})? ahead) async {
    if (ahead != null) {
      await ahead.sealed.then<void>((_) {}, onError: (Object _) {});
    }
  }

  Future<void> close() async {
    final ({int index, Future<Uint8List> sealed})? ahead = _ahead;
    _ahead = null;
    await _settled(ahead);
    await _file.close();
  }
}
