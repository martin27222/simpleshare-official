// WHAT: Identität dieses Geräts: Geräteschlüssel, Gruppenschlüssel, WebDAV-Zugang (PROTOCOL §8).
// WHY: ein Objekt: alles Geheime wird zusammen geladen und zusammen gespeichert – nie teilweise.

import 'dart:convert';
import 'dart:typed_data';

import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';

const String _secretKey = 'identity';

/// Zugang zum WebDAV-Konto (ein App-Passwort pro Gerät, PLAN D4).
class WebDavAccount {
  const WebDavAccount({required this.baseUrl, required this.user, required this.password});

  factory WebDavAccount.fromJson(Map<String, Object?> json) => WebDavAccount(
    baseUrl: Uri.parse(readField<String>(json, 'url')),
    user: readField<String>(json, 'user'),
    password: readField<String>(json, 'password'),
  );

  /// Kein Konto: der Gruppen-Server ist ein Ordner im App-Datenordner (Plan F_freunde E1).
  /// WHY nur ein Kennzeichen statt Pfad: zieht der Datenordner um, stimmt der Ordner weiter;
  /// den Pfad bildet `openGroupServer` bei jedem Öffnen.
  factory WebDavAccount.local() =>
      WebDavAccount(baseUrl: Uri.parse('$_localScheme:'), user: '', password: '');

  final Uri baseUrl;
  final String user;
  final String password;

  /// Gerät ohne Konto.  WHY am Schema: WebDAV ist nur über https erlaubt (`isAllowedServerUrl`),
  /// diese Adresse kann also nie ein echtes Konto sein; `openDav` weist sie ab.
  bool get isLocal => baseUrl.scheme == _localScheme;

  static const String _localScheme = 'simpleshare-local';

  /// Zeigt auf denselben Server-Ordner wie [other] (Login egal).
  bool sameServer(WebDavAccount other) => sameServerUrl(baseUrl, other.baseUrl);

  Map<String, Object?> toJson() => <String, Object?>{
    'url': baseUrl.toString(),
    'user': user,
    'password': password,
  };
}

/// Zwei Server-Adressen meinen denselben Ordner.
/// WHY normalisiert: `…/dav` und `…/DAV.example/dav/` – Schreibweise von Host und Schluss-`/`
/// ändern den Ordner nicht.
bool sameServerUrl(Uri a, Uri b) {
  String key(Uri u) =>
      '${u.scheme}://${u.host.toLowerCase()}:${u.port}'
      '/${u.pathSegments.where((String s) => s.isNotEmpty).join('/')}';
  return key(a) == key(b);
}

class Identity {
  Identity._({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.createdAt,
    required this.keyPair,
    required this.master,
    required this.keys,
    required this.account,
    required this.serverSince,
  });

  final String deviceId;
  final String name;
  final DevicePlatform platform;
  final DateTime createdAt;
  final DeviceKeyPair keyPair;
  final Uint8List master;
  final GroupKeys keys;
  final WebDavAccount account;

  /// Gerät ohne Konto, nur zum Teilen mit Freunden in der Nähe (Plan F_freunde E3).
  bool get localOnly => account.isLocal;

  /// Seit wann dieses Gerät [account] nutzt, wenn es umgezogen ist (PLAN D41); `null` = seit der
  /// Einrichtung.  WHY: ältere Umzugs-Hinweise auf diesem Server sind überholt (Rückumzug).
  final DateTime? serverSince;

  static Future<Identity> create({
    required String deviceId,
    required String name,
    required DevicePlatform platform,
    required DateTime createdAt,
    required DeviceKeyPair keyPair,
    required Uint8List master,
    required WebDavAccount account,
    DateTime? serverSince,
  }) async => Identity._(
    deviceId: checkId(deviceId, 'deviceId'),
    name: name,
    platform: platform,
    createdAt: createdAt,
    keyPair: keyPair,
    master: master,
    keys: await GroupKeys.fromMaster(master),
    account: account,
    serverSince: serverSince,
  );

  /// Dieselbe Identität auf einem anderen Gruppen-Server (Umzug, PLAN D41), ab [since].
  Identity withAccount(WebDavAccount next, DateTime since) => Identity._(
    deviceId: deviceId,
    name: name,
    platform: platform,
    createdAt: createdAt,
    keyPair: keyPair,
    master: master,
    keys: keys,
    account: next,
    serverSince: since,
  );

  /// Eigener Eintrag für die Geräteliste, noch ohne Zulassung.
  DeviceRecord unapprovedRecord() => DeviceRecord(
    id: deviceId,
    name: name,
    platform: platform,
    publicKey: keyPair.publicKey,
    createdAt: createdAt,
    approvedBy: null,
    approvalSig: null,
  );

  /// `null` = Gerät ist noch nicht eingerichtet.
  static Future<Identity?> load(SecretStore secrets) async {
    final String? stored = await secrets.read(_secretKey);
    if (stored == null) {
      return null;
    }
    final Object? json = jsonDecode(stored);
    if (json is! Map<String, Object?>) {
      throw const FormatException('Identität: kein JSON-Objekt');
    }
    return create(
      deviceId: readId(json, 'deviceId'),
      name: readField<String>(json, 'name'),
      platform: readEnum(json, 'platform', DevicePlatform.values),
      createdAt: readTime(json, 'createdAt'),
      keyPair: await DeviceKeyPair.fromSeed(readBytes(json, 'seed', signingSeedBytes)),
      master: readBytes(json, 'master', 32),
      account: WebDavAccount(
        baseUrl: Uri.parse(readField<String>(json, 'davUrl')),
        user: readField<String>(json, 'davUser'),
        password: readField<String>(json, 'davPassword'),
      ),
      serverSince: json['serverSince'] == null ? null : readTime(json, 'serverSince'),
    );
  }

  Future<void> save(SecretStore secrets) => secrets.write(
    _secretKey,
    jsonEncode(<String, Object?>{
      'deviceId': deviceId,
      'name': name,
      'platform': platform.name,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'seed': b64Encode(keyPair.seed),
      'master': b64Encode(master),
      'davUrl': account.baseUrl.toString(),
      'davUser': account.user,
      'davPassword': account.password,
      'serverSince': serverSince?.millisecondsSinceEpoch,
    }),
  );

  static Future<void> erase(SecretStore secrets) => secrets.delete(_secretKey);
}
