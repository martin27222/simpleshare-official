// WHAT: Serialisieren + verschlüsseln + signieren aller Protokoll-Bausteine (PROTOCOL §3).
// WHY: ein Modul: WebDAV und Direktweg nutzen dieselben Bytes (PLAN D20) → ein Krypto-Codepfad.

import 'dart:convert';
import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';

const String _prefix = 'ss/v${config.protocolVersion}';

/// Zusatzdaten (AAD) je Baustein.  WHY: bindet jeden Baustein an Typ und ID –
/// eine Datei lässt sich auf dem Server nicht unbemerkt an eine andere Stelle legen.
abstract final class Aad {
  static Uint8List manifest(String itemId) => utf8Bytes('$_prefix/manifest/$itemId');

  static Uint8List device(String deviceId) => utf8Bytes('$_prefix/device/$deviceId');

  static Uint8List ack(String itemId, String deviceId) =>
      utf8Bytes('$_prefix/ack/$itemId/$deviceId');

  /// Abbruch durch den Absender (Direktweg).
  static Uint8List cancel(String itemId) => utf8Bytes('$_prefix/cancel/$itemId');

  static Uint8List presence(String deviceId) => utf8Bytes('$_prefix/presence/$deviceId');

  /// Eintrag der Freundesliste auf WebDAV (F4).
  static Uint8List friend(String friendId) => utf8Bytes('$_prefix/friend/$friendId');

  /// Liste der eigenen Geräte für einen Freund, vom gekoppelten Gerät [from] signiert (F4).
  static Uint8List friendDevices(String from) => utf8Bytes('$_prefix/friend-devices/$from');

  static Uint8List link(String linkId) => utf8Bytes('$_prefix/link/$linkId');

  /// Umzugs-Hinweis auf dem alten Server (PROTOCOL §5 „Server-Umzug").  Ohne ID: es gibt genau einen.
  static Uint8List get moved => utf8Bytes('$_prefix/moved');

  static Uint8List get check => utf8Bytes('$_prefix/check');

  /// Direktweg (PROTOCOL §6).  WHY zwei Werte: eine Anfrage lässt sich nie als Antwort zurückspielen.
  static Uint8List get hello => utf8Bytes('$_prefix/hello');

  static Uint8List get helloOk => utf8Bytes('$_prefix/hello-ok');

  static Uint8List chunk(String itemId, int index, {required bool isLast}) =>
      concatBytes(<List<int>>[
        utf8Bytes('$_prefix/chunk/$itemId'),
        u32be(index),
        <int>[if (isLast) 1 else 0],
      ]);
}

/// Nachricht, die ein vertrautes Gerät beim Zulassen signiert (PROTOCOL §4).
Uint8List approvalMessage(String deviceId, Uint8List publicKey) =>
    concatBytes(<List<int>>[utf8Bytes('$_prefix/approve/$deviceId'), publicKey]);

enum CodecFailure {
  /// Falscher Schlüssel, falsche Stelle (AAD) oder veränderte Daten.
  undecryptable,

  /// Entschlüsselt, aber kein gültiger Inhalt.
  malformed,
}

class CodecException implements Exception {
  const CodecException(this.failure, this.message);

  final CodecFailure failure;
  final String message;

  @override
  String toString() => 'CodecException(${failure.name}): $message';
}

/// Kanonische Bytes: UTF-8 JSON, Schlüssel alphabetisch, ohne Leerzeichen.
/// WHY: Signatur braucht eine eindeutige Byte-Folge je Inhalt.
Uint8List canonicalJson(Object? value) => utf8Bytes(jsonEncode(_canonicalize(value)));

Object? _canonicalize(Object? value) => switch (value) {
  null || bool() || String() || int() => value,
  final List<Object?> list => list.map(_canonicalize).toList(),
  final Map<String, Object?> map => <String, Object?>{
    for (final String key in map.keys.toList()..sort()) key: _canonicalize(map[key]),
  },
  _ => throw FormatException('Typ ${value.runtimeType} ist im Protokoll nicht erlaubt'),
};

Map<String, Object?> _parseObject(Uint8List bytes) {
  try {
    final Object? parsed = jsonDecode(utf8.decode(bytes));
    if (parsed is Map<String, Object?>) {
      return parsed;
    }
  } on FormatException {
    // fällt unten in den gemeinsamen Fehler
  }
  throw const CodecException(CodecFailure.malformed, 'kein JSON-Objekt');
}

/// Verschlüsselt ein JSON-Objekt mit zufälliger Nonce.
Future<Uint8List> sealJson({
  required Uint8List key,
  required Uint8List aad,
  required Map<String, Object?> json,
}) => aeadSealRandomNonce(key: key, plaintext: canonicalJson(json), aad: aad);

Future<Map<String, Object?>> openJson({
  required Uint8List key,
  required Uint8List aad,
  required Uint8List sealed,
}) async {
  final Uint8List plain;
  try {
    plain = await aeadOpen(key: key, sealed: sealed, aad: aad);
  } on AeadException catch (e) {
    throw CodecException(CodecFailure.undecryptable, e.message);
  }
  return _parseObject(plain);
}

/// Entschlüsselte Hülle `{"body":…,"sig":…}`.  Die Signatur ist noch NICHT geprüft.
class SignedEnvelope {
  SignedEnvelope._(this.body, this.signature);

  final Map<String, Object?> body;
  final Uint8List signature;

  /// Prüft die Signatur gegen den Schlüssel, dem der Aufrufer vertraut.
  Future<bool> isSignedBy(Uint8List publicKey) =>
      verifySignature(publicKey: publicKey, message: canonicalJson(body), signature: signature);
}

Future<Uint8List> sealSigned({
  required Uint8List key,
  required Uint8List aad,
  required Map<String, Object?> body,
  required DeviceKeyPair signer,
}) async {
  final Uint8List signature = await signer.sign(canonicalJson(body));
  return sealJson(
    key: key,
    aad: aad,
    json: <String, Object?>{'body': body, 'sig': b64Encode(signature)},
  );
}

Future<SignedEnvelope> openSigned({
  required Uint8List key,
  required Uint8List aad,
  required Uint8List sealed,
}) async {
  final Map<String, Object?> envelope = await openJson(key: key, aad: aad, sealed: sealed);
  if (envelope case {'body': final Map<String, Object?> body, 'sig': final String sig}) {
    try {
      return SignedEnvelope._(body, b64Decode(sig));
    } on FormatException {
      // fällt unten in den gemeinsamen Fehler
    }
  }
  throw const CodecException(CodecFailure.malformed, 'Hülle ohne body/sig');
}

/// Chunk-Nonce: 8 Nullbytes ‖ u32be(i).
/// WHY Zähler: der DEK gilt nur für ein Element → jede Nonce kommt genau einmal vor.
/// Voraussetzung: der Klartext eines Elements ändert sich nach der Vorbereitung nie.
Uint8List _chunkNonce(int index) => concatBytes(<List<int>>[Uint8List(8), u32be(index)]);

Future<Uint8List> sealChunk({
  required Uint8List dek,
  required String itemId,
  required int index,
  required bool isLast,
  required List<int> plaintext,
}) => aeadSeal(
  key: dek,
  nonce: _chunkNonce(index),
  plaintext: plaintext,
  aad: Aad.chunk(itemId, index, isLast: isLast),
);

/// Wirft [AeadException] bei falschem Schlüssel, vertauschtem oder abgeschnittenem Chunk.
Future<Uint8List> openChunk({
  required Uint8List dek,
  required String itemId,
  required int index,
  required bool isLast,
  required Uint8List sealed,
}) => aeadOpen(
  key: dek,
  sealed: sealed,
  aad: Aad.chunk(itemId, index, isLast: isLast),
);

/// Prüfwert für `group.json` (PROTOCOL §2).
Future<Uint8List> sealGroupCheck(Uint8List checkKey) =>
    aeadSealRandomNonce(key: checkKey, plaintext: Aad.check, aad: Aad.check);

/// `true`, wenn der aus dem eingegebenen Code abgeleitete Schlüssel zur Gruppe passt.
Future<bool> verifyGroupCheck(Uint8List checkKey, Uint8List check) async {
  try {
    final Uint8List plain = await aeadOpen(key: checkKey, sealed: check, aad: Aad.check);
    return constantTimeEquals(plain, Aad.check);
  } on AeadException {
    return false;
  }
}
