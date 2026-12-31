// WHAT: Eintrag „Meine Links" (PLAN_PUBLIC_LINKS L8): liegt verschlüsselt + signiert bei der Gruppe.
// WHY: bei der Gruppe: jedes eigene Gerät soll den Link erneut senden und widerrufen können.

import 'dart:typed_data';

import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';

const int _sha256Bytes = 32;

class LinkRecord {
  LinkRecord({
    required this.linkId,
    required this.key,
    required this.pageUrl,
    required this.name,
    required this.kind,
    required this.size,
    required this.createdAt,
    required this.expiresAt,
    required this.creator,
    required this.pageSha256,
  }) {
    checkId(linkId, 'linkId');
    checkId(creator, 'creator');
    if (key.length != aeadKeyBytes) {
      throw const FormatException('Link-Schlüssel hat die falsche Länge');
    }
    // WHY eng: ein Eintrag bestimmt, wohin „Kopieren" zeigt und was die Pflege abruft.
    final bool urlOk =
        pageUrl.isScheme('https') &&
        pageUrl.host.isNotEmpty &&
        !pageUrl.hasFragment &&
        !pageUrl.hasQuery &&
        pageUrl.userInfo.isEmpty &&
        pageUrl.path.endsWith('/${LinkPaths.linkDir(linkId)}/');
    if (!urlOk) {
      throw const FormatException('Link-Adresse muss https://…/s/<linkId>/ sein');
    }
    if (pageSha256.length != _sha256Bytes) {
      throw const FormatException('Prüfsumme der Seite hat die falsche Länge');
    }
  }

  factory LinkRecord.fromJson(Map<String, Object?> json) => LinkRecord(
    linkId: readId(json, 'linkId'),
    key: readBytes(json, 'key', aeadKeyBytes),
    pageUrl: Uri.parse(readField<String>(json, 'url')),
    name: readField<String>(json, 'name'),
    kind: readEnum(json, 'kind', LinkKind.values),
    size: readField<int>(json, 'size'),
    createdAt: readTime(json, 'createdAt'),
    expiresAt: readTime(json, 'expiresAt'),
    creator: readId(json, 'creator'),
    pageSha256: readBytes(json, 'pageSha256', _sha256Bytes),
  );

  final String linkId;
  final Uint8List key;

  /// Seite ohne Schlüssel (`…/s/<linkId>/`).
  final Uri pageUrl;
  final String name;
  final LinkKind kind;
  final int size;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String creator;

  /// SHA-256 der Entschlüsselungsseite, die beim Erstellen hochgeladen wurde.
  /// WHY im Eintrag: die Pflege vergleicht mit DIESER Seite, nicht mit der Seite der eigenen
  /// App-Version – ein App-Update widerruft sonst alle Links (Prüfung M1).
  final Uint8List pageSha256;

  /// Zum Kopieren/Teilen.
  String get link => shareableLink(pageUrl, key);

  /// Liegt der Link unter [publicBase]?
  bool isOnSite(Uri publicBase) => pageUrl == linkPageUrl(publicBase, linkId);

  bool isExpiredAt(DateTime now) => !now.isBefore(expiresAt);

  Map<String, Object?> toJson() => <String, Object?>{
    'linkId': linkId,
    'key': b64Encode(key),
    'url': pageUrl.toString(),
    'name': name,
    'kind': kind.name,
    'size': size,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'expiresAt': expiresAt.millisecondsSinceEpoch,
    'creator': creator,
    'pageSha256': b64Encode(pageSha256),
  };
}

Future<Uint8List> sealLinkRecord({
  required Uint8List metaKey,
  required LinkRecord record,
  required DeviceKeyPair signer,
}) => sealSigned(key: metaKey, aad: Aad.link(record.linkId), body: record.toJson(), signer: signer);

/// `null`, wenn der Eintrag nicht von einem vertrauten Gerät stammt oder nicht zum Namen passt.
/// [publicKeyOf]: Schlüssel eines vertrauten Geräts, sonst `null`.
/// Wirft [CodecException] oder [FormatException] bei kaputten Daten.
Future<LinkRecord?> openLinkRecord({
  required Uint8List metaKey,
  required String linkId,
  required Uint8List sealed,
  required Uint8List? Function(String deviceId) publicKeyOf,
}) async {
  final SignedEnvelope envelope = await openSigned(
    key: metaKey,
    aad: Aad.link(linkId),
    sealed: sealed,
  );
  final LinkRecord record = LinkRecord.fromJson(envelope.body);
  final Uint8List? publicKey = publicKeyOf(record.creator);
  if (record.linkId != linkId || publicKey == null || !await envelope.isSignedBy(publicKey)) {
    return null;
  }
  return record;
}
