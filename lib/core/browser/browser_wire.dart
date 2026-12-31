// WHAT: Ende-zu-Ende-Format zwischen App und Browser-Seite (PLAN D42 N6): Schlüssel im Link-Fragment, jede Nachricht AES-256-GCM mit Zufalls-Nonce und Zusatzdaten (AAD), die sie an genau eine Stelle der Sitzung binden.
// WHY: eigenes Modul: `assets/browser/wire.js` liest und schreibt genau diese Bytes – jede Änderung hier dort gleich (Test: `test/core/browser/page_e2e_test.dart`).

import 'dart:convert';
import 'dart:typed_data';

import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';

/// Präfix in jeder AAD.  WHY eigenes Präfix: kein Chiffrat dieser Seite passt in ein anderes Format.
const String browserWirePrefix = 'ssb/v1';

/// Mehraufwand je verschlüsselter Nachricht: Nonce + Tag.
const int browserWireOverhead = aeadNonceBytes + aeadTagBytes;

/// Wer spricht: Browser → App ([up]) oder App → Browser ([down]).
enum WireDirection { up, down }

/// Wofür eine Nachricht gilt.  [file] = Chunk einer Datei, [get] = Anfrage nach einem Chunk.
enum WireOp { info, announce, file, get, done }

/// Schlüssel als Text für das Link-Fragment: Base64url ohne `=` (43 Zeichen).
String encodeSessionKey(Uint8List key) {
  if (key.length != aeadKeyBytes) {
    throw ArgumentError.value(key.length, 'key', 'muss 32 Byte lang sein');
  }
  return base64Url.encode(key).replaceAll('=', '');
}

/// Gegenstück zu [encodeSessionKey]; wirft [FormatException].
Uint8List parseSessionKey(String text) {
  if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(text)) {
    throw const FormatException('Schlüssel im Link ungültig');
  }
  return base64Url.decode('$text=');
}

/// Chunks einer Datei.  Auch eine leere Datei hat einen (leeren) Chunk.
int wireChunkCount(int size, int chunkBytes) =>
    size == 0 ? 1 : (size + chunkBytes - 1) ~/ chunkBytes;

/// Klartextlänge von Chunk [index].
int wireChunkLength(int size, int chunkBytes, int index) {
  final int count = wireChunkCount(size, chunkBytes);
  RangeError.checkValidIndex(index, null, 'index', count);
  return index < count - 1 ? chunkBytes : size - chunkBytes * (count - 1);
}

/// Wo eine Nachricht hingehört.  Für [WireOp.info]/[WireOp.announce]/[WireOp.done] gilt
/// Datei 0, Chunk 0, letzter Chunk.
class WireSlot {
  const WireSlot(this.direction, this.op, {this.file = 0, this.chunk = 0, this.last = true});

  final WireDirection direction;
  final WireOp op;
  final int file;
  final int chunk;
  final bool last;
}

/// Schlüssel + Token einer Sitzung.  Alle Ver- und Entschlüsselung der Seite läuft hier durch.
class WireSession {
  WireSession({required this.key, required this.token}) {
    if (key.length != aeadKeyBytes) {
      throw ArgumentError.value(key.length, 'key', 'muss 32 Byte lang sein');
    }
    if (!isValidId(token)) {
      throw ArgumentError.value(token, 'token', 'kein gültiges Token');
    }
  }

  final Uint8List key;
  final String token;

  /// `ssb/v1|<token>|<richtung>|<vorgang>|<datei>|<chunk>|<0/1>`.  WHY Text mit `|`: jedes Feld hat
  /// einen festen Zeichenvorrat ohne `|` → eindeutig, in JS und Dart gleich einfach.
  Uint8List aad(WireSlot slot) => utf8Bytes(
    '$browserWirePrefix|$token|${slot.direction.name}|${slot.op.name}|'
    '${slot.file}|${slot.chunk}|${slot.last ? 1 : 0}',
  );

  Future<Uint8List> seal(WireSlot slot, List<int> plaintext) =>
      aeadSealRandomNonce(key: key, plaintext: plaintext, aad: aad(slot));

  /// Wirft [AeadException], wenn die Nachricht nicht genau zu [slot] und diesem Schlüssel passt.
  Future<Uint8List> open(WireSlot slot, Uint8List sealed) =>
      aeadOpen(key: key, sealed: sealed, aad: aad(slot));

  Future<Uint8List> sealJson(WireSlot slot, Object? json) =>
      seal(slot, utf8.encode(jsonEncode(json)));

  /// Wirft [AeadException] oder [FormatException].
  Future<Object?> openJson(WireSlot slot, Uint8List sealed) async =>
      jsonDecode(utf8.decode(await open(slot, sealed)));
}
