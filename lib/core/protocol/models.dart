// WHAT: Protokoll-Modelle (PROTOCOL §2, §4): Manifest, DeviceRecord, Ack, GroupFile.
// WHY: strenge fromJson: Inhalte stammen von anderen Geräten oder vom Server → nie ungeprüft nutzen.

import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/webdav/server_url.dart';

enum ItemKind { file, text, link, image }

enum DevicePlatform { android, macos, linux, windows }

const int _sha256Bytes = 32;
const int _maxMimeLength = 255;
const int maxDeviceNameLength = 64;

/// Gibt [name] zurück; wirft [FormatException], wenn er leer oder zu lang ist.
String checkDeviceName(String name) {
  if (name.isEmpty || name.length > maxDeviceNameLength) {
    throw const FormatException('Gerätename leer oder zu lang');
  }
  return name;
}

/// Beschreibt ein Element (PROTOCOL §4).  Zeiten: Millisekunden seit 1970, UTC.
class Manifest {
  Manifest({
    required this.itemId,
    required this.sender,
    required this.recipients,
    required this.createdAt,
    required this.kind,
    required this.clipboard,
    required this.ttlSec,
    required this.batchId,
    required this.name,
    required this.mime,
    required this.size,
    required this.sha256,
    required this.chunkSize,
    required this.chunkCount,
    required this.dek,
  }) {
    checkId(itemId, 'itemId');
    checkId(sender, 'sender');
    if (recipients.isEmpty || recipients.toSet().length != recipients.length) {
      throw const FormatException('recipients leer oder doppelt');
    }
    for (final String r in recipients) {
      checkId(r, 'recipients');
    }
    if (batchId != null) {
      checkId(batchId!, 'batchId');
    }
    if (ttlSec != null && ttlSec! <= 0) {
      throw const FormatException('ttlSec muss positiv sein');
    }
    if (name.length > config.maxNameLength || mime.length > _maxMimeLength) {
      throw const FormatException('name oder mime zu lang');
    }
    if (size < 0 || size > config.maxItemBytes) {
      throw const FormatException('size außerhalb der Grenze');
    }
    if (chunkSize <= 0 || chunkSize > config.chunkBytes) {
      throw const FormatException('chunkSize außerhalb der Grenze');
    }
    if (chunkCount != chunkCountFor(size, chunkSize) || chunkCount > config.maxChunkCount) {
      throw const FormatException('chunkCount passt nicht zu size oder ist zu groß');
    }
    if (sha256.length != _sha256Bytes || dek.length != aeadKeyBytes) {
      throw const FormatException('sha256 oder dek hat die falsche Länge');
    }
  }

  factory Manifest.fromJson(Map<String, Object?> json) {
    if (readField<int>(json, 'v') != config.protocolVersion) {
      throw const FormatException('unbekannte Protokollversion');
    }
    return Manifest(
      itemId: readId(json, 'itemId'),
      sender: readId(json, 'sender'),
      recipients: readIdList(json, 'recipients'),
      createdAt: readTime(json, 'createdAt'),
      kind: readEnum(json, 'kind', ItemKind.values),
      clipboard: readField<bool>(json, 'clipboard'),
      ttlSec: readOptional<int>(json, 'ttlSec'),
      batchId: readOptional<String>(json, 'batchId'),
      name: readField<String>(json, 'name'),
      mime: readField<String>(json, 'mime'),
      size: readField<int>(json, 'size'),
      sha256: readBytes(json, 'sha256', _sha256Bytes),
      chunkSize: readField<int>(json, 'chunkSize'),
      chunkCount: readField<int>(json, 'chunkCount'),
      dek: readBytes(json, 'dek', aeadKeyBytes),
    );
  }

  final String itemId;
  final String sender;
  final List<String> recipients;
  final DateTime createdAt;
  final ItemKind kind;
  final bool clipboard;

  /// `null` = normale Frist (7 Tage).
  final int? ttlSec;
  final String? batchId;
  final String name;
  final String mime;
  final int size;
  final Uint8List sha256;
  final int chunkSize;
  final int chunkCount;
  final Uint8List dek;

  /// Auch ein leeres Element hat einen (leeren) Chunk.
  /// WHY: es gibt immer einen letzten Chunk, dessen `isLast` mitgeprüft wird.
  static int chunkCountFor(int size, int chunkSize) =>
      size == 0 ? 1 : (size + chunkSize - 1) ~/ chunkSize;

  /// Klartext-Länge von Chunk [index].
  int plainChunkLength(int index) {
    RangeError.checkValidIndex(index, null, 'index', chunkCount);
    return index < chunkCount - 1 ? chunkSize : size - chunkSize * (chunkCount - 1);
  }

  /// Gezielt an genau ein Gerät (PLAN D11) – im Unterschied zu „Alle".
  bool get isTargeted => recipients.length == 1;

  Map<String, Object?> toJson() => <String, Object?>{
    'v': config.protocolVersion,
    'itemId': itemId,
    'sender': sender,
    'recipients': recipients,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'kind': kind.name,
    'clipboard': clipboard,
    'ttlSec': ttlSec,
    'batchId': batchId,
    'name': name,
    'mime': mime,
    'size': size,
    'sha256': b64Encode(sha256),
    'chunkSize': chunkSize,
    'chunkCount': chunkCount,
    'dek': b64Encode(dek),
  };
}

/// Eintrag eines Geräts in der Geräteliste (PROTOCOL §4).
class DeviceRecord {
  DeviceRecord({
    required this.id,
    required this.name,
    required this.platform,
    required this.publicKey,
    required this.createdAt,
    required this.approvedBy,
    required this.approvalSig,
  }) {
    checkId(id, 'id');
    checkDeviceName(name);
    if (publicKey.length != signingPublicKeyBytes) {
      throw const FormatException('publicKey hat die falsche Länge');
    }
    if ((approvedBy == null) != (approvalSig == null)) {
      throw const FormatException('approvedBy und approvalSig gehören zusammen');
    }
    if (approvedBy != null) {
      checkId(approvedBy!, 'approvedBy');
    }
    if (approvalSig != null && approvalSig!.length != signatureBytes) {
      throw const FormatException('approvalSig hat die falsche Länge');
    }
  }

  factory DeviceRecord.fromJson(Map<String, Object?> json) => DeviceRecord(
    id: readId(json, 'id'),
    name: readField<String>(json, 'name'),
    platform: readEnum(json, 'platform', DevicePlatform.values),
    publicKey: readBytes(json, 'publicKey', signingPublicKeyBytes),
    createdAt: readTime(json, 'createdAt'),
    approvedBy: readOptional<String>(json, 'approvedBy'),
    approvalSig: json['approvalSig'] == null
        ? null
        : readBytes(json, 'approvalSig', signatureBytes),
  );

  final String id;
  final String name;
  final DevicePlatform platform;
  final Uint8List publicKey;
  final DateTime createdAt;
  final String? approvedBy;
  final Uint8List? approvalSig;

  DeviceRecord withApproval({required String approvedBy, required Uint8List approvalSig}) =>
      DeviceRecord(
        id: id,
        name: name,
        platform: platform,
        publicKey: publicKey,
        createdAt: createdAt,
        approvedBy: approvedBy,
        approvalSig: approvalSig,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'platform': platform.name,
    'publicKey': b64Encode(publicKey),
    'createdAt': createdAt.millisecondsSinceEpoch,
    'approvedBy': approvedBy,
    'approvalSig': approvalSig == null ? null : b64Encode(approvalSig!),
  };
}

/// Empfangsbestätigung (PROTOCOL §4).  Mit [declined] = Absage: der Empfänger hat abgebrochen
/// und will das Element nicht (PROTOCOL §5 „Abbrechen").
/// WHY dieselbe Datei wie die Bestätigung: Aufräum-Regeln und Prüfung gelten unverändert –
/// der Empfänger ist mit dem Element fertig, so oder so.
class Ack {
  Ack({
    required this.itemId,
    required this.deviceId,
    required this.receivedAt,
    required this.declined,
  }) {
    checkId(itemId, 'itemId');
    checkId(deviceId, 'deviceId');
  }

  factory Ack.fromJson(Map<String, Object?> json) => Ack(
    itemId: readId(json, 'itemId'),
    deviceId: readId(json, 'deviceId'),
    receivedAt: readTime(json, 'receivedAt'),
    // WHY optional: Bestätigungen älterer Versionen kennen das Feld nicht.
    declined: readOptional<bool>(json, 'declined') ?? false,
  );

  final String itemId;
  final String deviceId;

  /// Bei einer Absage: Zeitpunkt der Absage.
  final DateTime receivedAt;
  final bool declined;

  Map<String, Object?> toJson() => <String, Object?>{
    'itemId': itemId,
    'deviceId': deviceId,
    'receivedAt': receivedAt.millisecondsSinceEpoch,
    // WHY nur wenn gesetzt: eine normale Bestätigung bleibt Byte für Byte wie bisher.
    if (declined) 'declined': true,
  };
}

/// Absender bricht ein Element ab, das er gerade direkt sendet (PROTOCOL §6 „Abbrechen").
/// WHY signiert: die Session-Kennung reist im Klartext; wer sie mitliest, darf eine Zustellung
/// stören, aber nicht im Namen des Absenders absagen.
class SenderCancel {
  SenderCancel({required this.itemId, required this.sender}) {
    checkId(itemId, 'itemId');
    checkId(sender, 'sender');
  }

  factory SenderCancel.fromJson(Map<String, Object?> json) =>
      SenderCancel(itemId: readId(json, 'itemId'), sender: readId(json, 'sender'));

  final String itemId;
  final String sender;

  Map<String, Object?> toJson() => <String, Object?>{'itemId': itemId, 'sender': sender};
}

/// Art einer Adresse (PROTOCOL §4 „Presence", PLAN D19): bestimmt die Reihenfolge der Wege.
enum AddressKind { lan, tailnet }

class PresenceAddress {
  const PresenceAddress({required this.ip, required this.kind});

  factory PresenceAddress.fromJson(Map<String, Object?> json) =>
      PresenceAddress(ip: _ip(json), kind: readEnum(json, 'kind', AddressKind.values));

  static String _ip(Map<String, Object?> json) {
    final String ip = readField<String>(json, 'ip');
    // WHY Länge: längste IPv6-Schreibweise hat 45 Zeichen; mehr ist keine Adresse.
    if (ip.isEmpty || ip.length > 45) {
      throw const FormatException('ip leer oder zu lang');
    }
    return ip;
  }

  final String ip;
  final AddressKind kind;

  Map<String, Object?> toJson() => <String, Object?>{'ip': ip, 'kind': kind.name};
}

/// Adressbuch-Eintrag eines Geräts (PROTOCOL §4, §7).  Signiert vom Gerät selbst.
class Presence {
  Presence({
    required this.deviceId,
    required this.port,
    required this.addrs,
    required this.updatedAt,
  }) {
    checkId(deviceId, 'deviceId');
    checkPort(port);
    if (addrs.length > config.maxPresenceAddresses) {
      throw const FormatException('zu viele Adressen');
    }
  }

  factory Presence.fromJson(Map<String, Object?> json) => Presence(
    deviceId: readId(json, 'deviceId'),
    port: readField<int>(json, 'port'),
    addrs: readField<List<Object?>>(json, 'addrs')
        .map(
          (Object? e) => e is Map<String, Object?>
              ? PresenceAddress.fromJson(e)
              : throw const FormatException('addrs: kein Objekt'),
        )
        .toList(),
    updatedAt: readTime(json, 'updatedAt'),
  );

  final String deviceId;
  final int port;
  final List<PresenceAddress> addrs;
  final DateTime updatedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'deviceId': deviceId,
    'port': port,
    'addrs': addrs.map((PresenceAddress a) => a.toJson()).toList(),
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };
}

int checkPort(int port) {
  if (port < 1 || port > 65535) {
    throw const FormatException('port außerhalb 1..65535');
  }
  return port;
}

/// Umzugs-Hinweis (PROTOCOL §4): die Gruppe zog von [from] nach [url].  Signiert von [by].
/// WHY nur die Adresse: das Login gibt jedes Gerät selbst ein (PLAN D4).
/// WHY [from]: ein Hinweis, den jemand auf einen anderen Server kopiert, gilt dort nicht.
class ServerMoveNotice {
  ServerMoveNotice({
    required this.url,
    required this.from,
    required this.by,
    required this.movedAt,
  }) {
    checkMoveUrl(url);
    checkMoveUrl(from);
    checkId(by, 'by');
  }

  factory ServerMoveNotice.fromJson(Map<String, Object?> json) => ServerMoveNotice(
    url: Uri.parse(readField<String>(json, 'url')),
    from: Uri.parse(readField<String>(json, 'from')),
    by: readId(json, 'by'),
    movedAt: readTime(json, 'movedAt'),
  );

  final Uri url;
  final Uri from;
  final String by;
  final DateTime movedAt;

  Map<String, Object?> toJson() => <String, Object?>{
    'url': url.toString(),
    'from': from.toString(),
    'by': by,
    'movedAt': movedAt.millisecondsSinceEpoch,
  };
}

/// Ziel eines Umzugs: erlaubte Server-Adresse ohne Zugangsdaten in der Adresse.
/// WHY streng: die Adresse kommt vom Server und wird dem Nutzer vorgeschlagen.
Uri checkMoveUrl(Uri url) {
  if (!isAllowedServerUrl(url) ||
      url.userInfo.isNotEmpty ||
      url.toString().length > config.maxMoveUrlLength) {
    throw const FormatException('Umzugs-Adresse ungültig');
  }
  return url;
}

/// `group.json` (PROTOCOL §2): Klartext auf dem Server.
class GroupFile {
  GroupFile({required this.kdf, required this.check});

  factory GroupFile.fromJson(Map<String, Object?> json) {
    if (readField<int>(json, 'v') != config.protocolVersion) {
      throw const FormatException('unbekannte Protokollversion');
    }
    return GroupFile(
      kdf: KdfParams.fromJson(readField<Map<String, Object?>>(json, 'kdf')),
      check: b64Decode(readField<String>(json, 'check')),
    );
  }

  final KdfParams kdf;

  /// AEAD(K_check, …): beweist beim Beitritt, dass der eingegebene Code stimmt.
  final Uint8List check;

  Map<String, Object?> toJson() => <String, Object?>{
    'v': config.protocolVersion,
    'kdf': kdf.toJson(),
    'check': b64Encode(check),
  };
}
