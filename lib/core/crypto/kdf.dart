// WHAT: Schlüsselableitung: Gruppen-Code → master (Argon2id) → Teilschlüssel (HKDF).
// WHY: Argon2id: der Code hat nur ~90 Bit; teures Ableiten bremst Durchprobieren.
// WHY `Dart…`-Klassen ausdrücklich: `Hmac.sha256()` u. ä. nehmen, was global registriert ist; auf Android registriert `cryptography_flutter` sich selbst und rechnet dann anders (leerer HMAC-Schlüssel → Fehler). Der Kern rechnet überall gleich; nur AES ist austauschbar (`aead.dart`).

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';

const int _keyBytes = 32;

/// KDF-Parameter aus `group.json` (PROTOCOL §2).
class KdfParams {
  KdfParams({
    required this.memoryKiB,
    required this.iterations,
    required this.parallelism,
    required this.salt,
  }) {
    _checkRange('m', memoryKiB, config.argon2MinMemoryKiB, config.argon2MaxMemoryKiB);
    _checkRange('t', iterations, config.argon2MinIterations, config.argon2MaxIterations);
    _checkRange('p', parallelism, 1, config.argon2MaxParallelism);
    if (salt.length != config.kdfSaltBytes) {
      throw const FormatException('KDF: salt hat falsche Länge');
    }
  }

  /// Neue Gruppe: Standardwerte aus der Config + frisches Salt.
  factory KdfParams.fresh() => KdfParams(
    memoryKiB: config.argon2MemoryKiB,
    iterations: config.argon2Iterations,
    parallelism: config.argon2Parallelism,
    salt: randomBytes(config.kdfSaltBytes),
  );

  /// Liest fremde Daten (Klartext vom Server) → streng prüfen.
  factory KdfParams.fromJson(Map<String, Object?> json) {
    if (json case {
      'alg': 'argon2id',
      'm': final int m,
      't': final int t,
      'p': final int p,
      'salt': final String salt,
    }) {
      return KdfParams(memoryKiB: m, iterations: t, parallelism: p, salt: b64Decode(salt));
    }
    throw const FormatException('KDF: unbekanntes Format');
  }

  final int memoryKiB;
  final int iterations;
  final int parallelism;
  final Uint8List salt;

  Map<String, Object?> toJson() => <String, Object?>{
    'alg': 'argon2id',
    'm': memoryKiB,
    't': iterations,
    'p': parallelism,
    'salt': b64Encode(salt),
  };

  static void _checkRange(String name, int value, int min, int max) {
    if (value < min || value > max) {
      throw FormatException('KDF: $name=$value außerhalb $min..$max');
    }
  }
}

/// Argon2id ohne Grenzprüfung.  Nur für [deriveMaster] und Testvektoren.
Future<Uint8List> argon2idRaw({
  required List<int> password,
  required List<int> salt,
  required int memoryKiB,
  required int iterations,
  required int parallelism,
  List<int> secret = const <int>[],
  List<int> associatedData = const <int>[],
}) async {
  final Argon2id algorithm = DartArgon2id(
    memory: memoryKiB,
    iterations: iterations,
    parallelism: parallelism,
    hashLength: _keyBytes,
  );
  final SecretKey key = await algorithm.deriveKey(
    secretKey: SecretKey(password),
    nonce: salt,
    optionalSecret: secret,
    associatedData: associatedData,
  );
  return Uint8List.fromList(await key.extractBytes());
}

/// `master` aus dem normalisierten Gruppen-Code.  Dauert absichtlich lange.
Future<Uint8List> deriveMaster(String normalizedCode, KdfParams params) => argon2idRaw(
  password: utf8Bytes(normalizedCode),
  salt: params.salt,
  memoryKiB: params.memoryKiB,
  iterations: params.iterations,
  parallelism: params.parallelism,
);

/// HKDF-SHA256 (RFC 5869).
Future<Uint8List> hkdfSha256({
  required List<int> keyMaterial,
  required List<int> info,
  List<int> salt = const <int>[],
  int length = _keyBytes,
}) async {
  final Hkdf hkdf = DartHkdf(hmac: const DartHmac(DartSha256()), outputLength: length);
  final SecretKeyData key = await hkdf.deriveKey(
    secretKey: SecretKey(keyMaterial),
    nonce: salt,
    info: info,
  );
  return Uint8List.fromList(key.bytes);
}

/// Teilschlüssel der Gruppe (PROTOCOL §2).  Je Zweck ein eigener Schlüssel.
class GroupKeys {
  GroupKeys._({required this.meta, required this.check, required this.direct});

  final Uint8List meta;
  final Uint8List check;
  final Uint8List direct;

  static Future<GroupKeys> fromMaster(Uint8List master) async {
    if (master.length != _keyBytes) {
      throw ArgumentError.value(master.length, 'master', 'muss 32 Byte lang sein');
    }
    Future<Uint8List> sub(String purpose) =>
        hkdfSha256(keyMaterial: master, info: utf8Bytes('ss/v${config.protocolVersion}/$purpose'));
    return GroupKeys._(
      meta: await sub('meta'),
      check: await sub('check'),
      direct: await sub('direct'),
    );
  }
}
