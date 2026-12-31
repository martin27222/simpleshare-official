// WHAT: Kopplung mit einem Freund: Nachrichten und Rechenschritte beider Seiten (PLAN D45, PROTOCOL_FREUNDE.md).
// WHY: Hash-Commitment (wie ZRTP): ein Angreifer im Netz muss seinen Schlüssel festlegen, bevor er den anderen sieht → er trifft die 4 Prüfwörter je Versuch höchstens mit 2^-51.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/crypto/x25519.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

const String _prefix = 'ss/v${config.protocolVersion}/pair';
const int _hashBytes = 32;

/// I = hat in der Liste getippt (sendet `commit`), R = wurde angetippt.
/// WHY je Rolle eigene AAD und Signatur: eine Visitenkarte lässt sich nie zurückspiegeln.
enum PairRole { initiator, responder }

/// `c = SHA-256("ss/v1/pair/commit" ‖ ephI)`.
Uint8List pairCommitment(Uint8List ephI) =>
    _sha256(<List<int>>[utf8Bytes('$_prefix/commit'), ephI]);

/// `th = SHA-256("ss/v1/pair" ‖ ephI ‖ ephR)` – Grundlage für Prüfwörter, Schlüssel, Signaturen.
Uint8List pairTranscript(Uint8List ephI, Uint8List ephR) =>
    _sha256(<List<int>>[utf8Bytes(_prefix), ephI, ephR]);

/// `K_pair = HKDF(X25519, salt th, info "ss/v1/pair")` = `master` der Freundschaft.
Future<Uint8List> pairMaster(EphemeralKey own, Uint8List remote, Uint8List th) async =>
    hkdfSha256(keyMaterial: await own.agree(remote), salt: th, info: utf8Bytes(_prefix));

Uint8List _sha256(List<List<int>> parts) =>
    Uint8List.fromList(hash.sha256.convert(concatBytes(parts)).bytes);

/// Ergebnis eines Versuchs, der kryptografisch gelang; gespeichert wird erst nach „Stimmt überein“.
class PairCandidate {
  PairCandidate({
    required this.attempt,
    required this.role,
    required this.peer,
    required this.master,
    required Uint8List transcript,
  }) : words = checkWords(transcript);

  /// Kennung des Versuchs (Hex).  WHY: die Oberfläche merkt sich die Wahl über die ID (Analyze 6).
  final String attempt;
  final PairRole role;
  final TrustedDevice peer;
  final Uint8List master;

  /// Die 4 Prüfwörter, die beide Seiten zeigen.
  final String words;
}

// --- Visitenkarte (Schritt 5) ---

/// Verschlüsselt und signiert die eigene Visitenkarte.  Die Signatur deckt [th] und [role] ab.
Future<Uint8List> sealPairCard({
  required Identity identity,
  required Uint8List master,
  required Uint8List th,
  required PairRole role,
}) async => sealSigned(
  key: await _cardKey(master),
  aad: _cardAad(role),
  body: <String, Object?>{
    'id': identity.deviceId,
    'name': identity.name,
    'platform': identity.platform.name,
    'publicKey': b64Encode(identity.keyPair.publicKey),
    'th': b64Encode(th),
    'role': role.name,
  },
  signer: identity.keyPair,
);

/// Öffnet die Visitenkarte der Gegenseite.  Wirft [CodecException] oder [FormatException], wenn
/// sie nicht aufgeht, nicht zu [th]/[role] passt oder nicht vom genannten Schlüssel signiert ist.
Future<TrustedDevice> openPairCard({
  required Uint8List sealed,
  required Uint8List master,
  required Uint8List th,
  required PairRole role,
}) async {
  final SignedEnvelope envelope = await openSigned(
    key: await _cardKey(master),
    aad: _cardAad(role),
    sealed: sealed,
  );
  final Map<String, Object?> body = envelope.body;
  final TrustedDevice peer = TrustedDevice(
    id: readId(body, 'id'),
    name: checkDeviceName(readField<String>(body, 'name')),
    platform: readEnum(body, 'platform', DevicePlatform.values),
    publicKey: readBytes(body, 'publicKey', 32),
  );
  final bool genuine =
      constantTimeEquals(readBytes(body, 'th', _hashBytes), th) &&
      readEnum(body, 'role', PairRole.values) == role &&
      await envelope.isSignedBy(peer.publicKey);
  if (!genuine) {
    throw const FormatException('Visitenkarte: falsche Signatur oder fremder Versuch');
  }
  return peer;
}

/// Eigener Schlüssel nur für die Visitenkarten.  WHY: `K_pair` wird danach `master` der
/// Freundschaft; dessen Teilschlüssel (meta, direct) dienen dem Senden (F3) – kein Schlüssel für
/// zwei Zwecke.
Future<Uint8List> _cardKey(Uint8List master) =>
    hkdfSha256(keyMaterial: master, info: utf8Bytes('$_prefix/card'));

Uint8List _cardAad(PairRole role) => utf8Bytes('$_prefix/card/${role.name}');

// --- Nachrichten (Klartext-JSON; geheim ist nur die Visitenkarte) ---

/// Antwort auf `/v1/pair/hello`: wer hier gerade koppeln will.
class PairHelloReply {
  PairHelloReply({required this.id, required this.name}) {
    checkId(id, 'id');
    checkDeviceName(name);
  }

  factory PairHelloReply.decode(Uint8List bytes) {
    final Map<String, Object?> json = _object(bytes);
    return PairHelloReply(id: readId(json, 'id'), name: readField<String>(json, 'name'));
  }

  final String id;
  final String name;

  Uint8List encode() => _encode(<String, Object?>{'id': id, 'name': name});
}

/// Schritt 1, I → R.
class PairCommit {
  PairCommit(this.commitment) {
    _checkLength(commitment, _hashBytes, 'c');
  }

  factory PairCommit.decode(Uint8List bytes) =>
      PairCommit(readBytes(_object(bytes), 'c', _hashBytes));

  final Uint8List commitment;

  Uint8List encode() => _encode(<String, Object?>{'c': b64Encode(commitment)});
}

/// Schritt 2, R → I.
class PairCommitReply {
  PairCommitReply({required this.attempt, required this.ephR}) {
    checkId(attempt, 'attempt');
    _checkLength(ephR, x25519KeyBytes, 'ephR');
  }

  factory PairCommitReply.decode(Uint8List bytes) {
    final Map<String, Object?> json = _object(bytes);
    return PairCommitReply(
      attempt: readId(json, 'attempt'),
      ephR: readBytes(json, 'ephR', x25519KeyBytes),
    );
  }

  final String attempt;
  final Uint8List ephR;

  Uint8List encode() => _encode(<String, Object?>{'attempt': attempt, 'ephR': b64Encode(ephR)});
}

/// Schritt 3 + 5, I → R: `ephI` aufdecken, Visitenkarte von I.
class PairReveal {
  PairReveal({required this.attempt, required this.ephI, required this.card}) {
    checkId(attempt, 'attempt');
    _checkLength(ephI, x25519KeyBytes, 'ephI');
  }

  factory PairReveal.decode(Uint8List bytes) {
    final Map<String, Object?> json = _object(bytes);
    return PairReveal(
      attempt: readId(json, 'attempt'),
      ephI: readBytes(json, 'ephI', x25519KeyBytes),
      card: b64Decode(readField<String>(json, 'card')),
    );
  }

  final String attempt;
  final Uint8List ephI;
  final Uint8List card;

  Uint8List encode() => _encode(<String, Object?>{
    'attempt': attempt,
    'ephI': b64Encode(ephI),
    'card': b64Encode(card),
  });
}

/// Schritt 5, R → I: Visitenkarte von R.
class PairRevealReply {
  PairRevealReply(this.card);

  factory PairRevealReply.decode(Uint8List bytes) =>
      PairRevealReply(b64Decode(readField<String>(_object(bytes), 'card')));

  final Uint8List card;

  Uint8List encode() => _encode(<String, Object?>{'card': b64Encode(card)});
}

Uint8List _encode(Map<String, Object?> json) => utf8Bytes(jsonEncode(json));

/// Wirft [FormatException] bei allem, was kein JSON-Objekt ist.
Map<String, Object?> _object(Uint8List bytes) {
  final Object? json = jsonDecode(utf8.decode(bytes));
  if (json is! Map<String, Object?>) {
    throw const FormatException('Kopplung: kein JSON-Objekt');
  }
  return json;
}

void _checkLength(Uint8List bytes, int length, String field) {
  if (bytes.length != length) {
    throw FormatException('Feld "$field" hat falsche Länge');
  }
}
