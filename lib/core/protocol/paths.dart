// WHAT: Server-Pfade (PROTOCOL §1): bauen und Dateinamen zurücklesen.
// WHY: eine Stelle: IDs landen in Pfaden; hier wird jede ID geprüft, bevor sie Teil eines Pfads wird.

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';

abstract final class ServerPaths {
  static const String root = config.serverRoot;
  static const String groupFile = '$root/group.json';
  static const String devicesDir = '$root/devices';
  static const String itemsDir = '$root/items';
  static const String presenceDir = '$root/presence';

  /// „Meine Links" (PLAN_PUBLIC_LINKS L8).  Nicht in [setupDirs]: entsteht beim ersten Link.
  static const String linksDir = '$root/links';

  /// Freundesliste der Gruppe (Plan F_freunde E12).  Nicht in [setupDirs]: entsteht beim ersten
  /// Freund.
  static const String friendsDir = '$root/friends';

  /// Umzugs-Hinweis (PROTOCOL §5 „Server-Umzug").  WHY im Geräte-Ordner: der wird bei jedem
  /// Abruf ohnehin gelistet → der Hinweis kostet keine zusätzliche Anfrage.
  static const String movedName = 'moved.bin';
  static const String movedFile = '$devicesDir/$movedName';
  static const String manifestName = 'manifest.bin';
  static const String manifestTmpName = 'manifest.tmp';

  /// Ordner, die bei der Einrichtung der Reihe nach angelegt werden.
  static List<String> get setupDirs {
    final List<String> segments = root.split('/');
    return <String>[
      for (int i = 1; i <= segments.length; i++) segments.take(i).join('/'),
      devicesDir,
      itemsDir,
      presenceDir,
    ];
  }

  static String deviceFile(String deviceId) => '$devicesDir/${_id(deviceId)}.bin';

  static String presenceFile(String deviceId) => '$presenceDir/${_id(deviceId)}.bin';

  static String friendFile(String friendId) => '$friendsDir/${_id(friendId)}.bin';

  static String? friendIdOf(String name) => _idFilePattern.firstMatch(name)?.group(1);

  static String linkRecordFile(String linkId) => '$linksDir/${_id(linkId)}.bin';

  /// Marke „Link wird hochgeladen" (PLAN_PUBLIC_LINKS L16).  Nur Ordner mit Marke und ohne
  /// Eintrag gelten als verwaist.  WHY in der Gruppe: der Upload-Ordner kann von mehreren
  /// Gruppen oder App-Versionen genutzt werden; die Marke zeigt, was DIESE Gruppe angelegt hat.
  static String linkPendingFile(String linkId) => '$linksDir/${_id(linkId)}.open';

  static String itemDir(String itemId) => '$itemsDir/${_id(itemId)}';

  static String manifestFile(String itemId) => '${itemDir(itemId)}/$manifestName';

  static String manifestTmpFile(String itemId) => '${itemDir(itemId)}/$manifestTmpName';

  static String chunkFile(String itemId, int index) => '${itemDir(itemId)}/${chunkName(index)}';

  static String ackFile(String itemId, String deviceId) =>
      '${itemDir(itemId)}/${ackName(deviceId)}';

  static String chunkName(int index) {
    if (index < 0 || index >= config.maxChunkCount) {
      throw RangeError.range(index, 0, config.maxChunkCount - 1, 'index');
    }
    return 'chunk-${index.toString().padLeft(5, '0')}.bin';
  }

  static String ackName(String deviceId) => 'ack-${_id(deviceId)}.bin';

  static final RegExp _chunkPattern = RegExp(r'^chunk-(\d{5})\.bin$');
  static final RegExp _ackPattern = RegExp(r'^ack-([0-9a-f]{32})\.bin$');
  static final RegExp _idFilePattern = RegExp(r'^([0-9a-f]{32})\.bin$');
  static final RegExp _linkPendingPattern = RegExp(r'^([0-9a-f]{32})\.open$');

  /// Rücklesen aus einer Server-Liste.  `null` = Name gehört nicht zu diesem Typ.
  static int? chunkIndexOf(String name) {
    final String? digits = _chunkPattern.firstMatch(name)?.group(1);
    return digits == null ? null : int.parse(digits);
  }

  static String? ackDeviceOf(String name) => _ackPattern.firstMatch(name)?.group(1);

  static String? deviceIdOf(String name) => _idFilePattern.firstMatch(name)?.group(1);

  static String? linkIdOf(String name) => _idFilePattern.firstMatch(name)?.group(1);

  static String? linkPendingIdOf(String name) => _linkPendingPattern.firstMatch(name)?.group(1);

  static String _id(String id) {
    if (!isValidId(id)) {
      throw ArgumentError.value(id, 'id', 'keine gültige ID');
    }
    return id;
  }
}
