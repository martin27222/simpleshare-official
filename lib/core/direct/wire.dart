// WHAT: Was auf dem Direktweg über die Leitung geht: Pfade, Kopf, `hello` (PROTOCOL §6).
// WHY: ein Modul für beide Seiten: Server und Client lesen und schreiben dieselben Namen und Felder aus derselben Stelle – sie können nicht auseinanderlaufen.

import 'dart:convert';
import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';

abstract final class DirectWire {
  static const String sessionHeader = 'x-ss-session';
  static const int nonceBytes = 16;
  static const int sessionBytes = 16;

  static const String _prefix = '/v${config.protocolVersion}';
  static const String helloPath = '$_prefix/hello';

  /// Kopplung mit Freunden (PROTOCOL_FREUNDE.md): `/v1/pair/<Schritt>`, nur POST.
  static String pairPath(PairStep step) => '$_prefix/pair/${step.name}';

  /// Geräteliste an einen Freund (PROTOCOL_FREUNDE §4), in einer Session.
  static const String friendDevicesPath = '$_prefix/friend/devices';

  static String itemPath(String itemId) => '$_prefix/items/${checkId(itemId, 'itemId')}';

  static String manifestPath(String itemId) => '${itemPath(itemId)}/manifest';

  static String chunkPath(String itemId, int index) =>
      '${itemPath(itemId)}/chunk-${RangeError.checkValueInInterval(index, 0, config.maxChunkCount - 1).toString().padLeft(5, '0')}';

  static String commitPath(String itemId) => '${itemPath(itemId)}/commit';

  static final RegExp _itemPattern = RegExp(
    '^$_prefix/items/([0-9a-f]{32})(?:/(manifest|commit|chunk-([0-9]{5})))?\$',
  );

  /// Erkennt einen Aufruf.  `null` = kein Aufruf dieses Protokolls (→ trennen).
  /// WHY so streng: jeder nicht genau passende Pfad ist ein Fremder oder ein Fehler.
  static DirectCall? parse(String method, Uri uri) {
    if (uri.hasQuery || uri.hasFragment) {
      return null;
    }
    if (uri.path == helloPath) {
      return method == 'POST' ? const HelloCall() : null;
    }
    for (final PairStep step in PairStep.values) {
      if (uri.path == pairPath(step)) {
        return method == 'POST' ? PairCall(step) : null;
      }
    }
    if (uri.path == friendDevicesPath) {
      return method == 'POST' ? const FriendDevicesCall() : null;
    }
    final RegExpMatch? match = _itemPattern.firstMatch(uri.path);
    if (match == null) {
      return null;
    }
    final String itemId = match.group(1)!;
    return switch ((method, match.group(2), match.group(3))) {
      ('GET', null, _) => ItemStateCall(itemId),
      ('DELETE', null, _) => CancelCall(itemId),
      ('PUT', 'manifest', _) => ManifestCall(itemId),
      ('POST', 'commit', _) => CommitCall(itemId),
      ('PUT', _, final String digits) => ChunkCall(itemId, int.parse(digits)),
      _ => null,
    };
  }
}

sealed class DirectCall {
  const DirectCall();
}

final class HelloCall extends DirectCall {
  const HelloCall();
}

/// Schritte der Kopplung (PROTOCOL_FREUNDE.md).
enum PairStep { hello, commit, reveal }

final class PairCall extends DirectCall {
  const PairCall(this.step);

  final PairStep step;
}

final class FriendDevicesCall extends DirectCall {
  const FriendDevicesCall();
}

sealed class ItemCall extends DirectCall {
  const ItemCall(this.itemId);

  final String itemId;
}

/// Welche Chunks hat der Empfänger schon (Fortsetzen)?
final class ItemStateCall extends ItemCall {
  const ItemStateCall(super.itemId);
}

final class ManifestCall extends ItemCall {
  const ManifestCall(super.itemId);
}

final class ChunkCall extends ItemCall {
  const ChunkCall(super.itemId, this.index);

  final int index;
}

final class CommitCall extends ItemCall {
  const CommitCall(super.itemId);
}

/// Absender bricht ab; Körper = signierte [SenderCancel]-Nachricht.
final class CancelCall extends ItemCall {
  const CancelCall(super.itemId);
}

/// Inhalt von `hello` (vor dem Verschlüsseln).
class HelloRequest {
  HelloRequest({required this.from, required this.to, required this.nonce, required this.port}) {
    checkId(from, 'from');
    checkId(to, 'to');
    if (port != null) {
      checkPort(port!);
    }
  }

  factory HelloRequest.fromJson(Map<String, Object?> json) => HelloRequest(
    from: readId(json, 'from'),
    to: readId(json, 'to'),
    nonce: readBytes(json, 'nonceC', DirectWire.nonceBytes),
    port: readOptional<int>(json, 'port'),
  );

  final String from;
  final String to;
  final Uint8List nonce;

  /// Port, auf dem der Absender selbst direkt empfängt; `null` = empfängt gerade nicht direkt.
  /// WHY: „Bescheid sagen" (PROTOCOL §7) – der Angesprochene prüft Adresse + Port mit eigenem `hello`.
  final int? port;

  Map<String, Object?> toJson() => <String, Object?>{
    'from': from,
    'to': to,
    'nonceC': b64Encode(nonce),
    'port': port,
  };
}

/// Signierter Inhalt von `hello-ok`.  [from] = das antwortende Gerät, [to] = der Anfragende.
class HelloReply {
  HelloReply({required this.from, required this.to, required this.nonce, required this.session}) {
    checkId(from, 'from');
    checkId(to, 'to');
  }

  factory HelloReply.fromJson(Map<String, Object?> json) => HelloReply(
    from: readId(json, 'from'),
    to: readId(json, 'to'),
    nonce: readBytes(json, 'nonceC', DirectWire.nonceBytes),
    session: hexEncode(readBytes(json, 'session', DirectWire.sessionBytes)),
  );

  final String from;
  final String to;
  final Uint8List nonce;

  /// Hex, so wie es im Kopf [DirectWire.sessionHeader] steht.
  final String session;

  Map<String, Object?> toJson() => <String, Object?>{
    'from': from,
    'to': to,
    'nonceC': b64Encode(nonce),
    'session': b64Encode(hexDecode(session)),
  };
}

/// Antwort auf [ItemStateCall]: Nummern der vorhandenen Chunks.
abstract final class ItemStateBody {
  static Uint8List encode(Iterable<int> chunks) =>
      utf8Bytes(jsonEncode(<String, Object?>{'chunks': chunks.toList()..sort()}));

  /// Wirft [FormatException], wenn die Antwort nicht zu einem Element mit [chunkCount] Chunks passt.
  static Set<int> decode(Uint8List bytes, int chunkCount) {
    final Object? json = jsonDecode(utf8.decode(bytes));
    if (json case {'chunks': final List<Object?> chunks}) {
      return chunks
          .map(
            (Object? e) => e is int && e >= 0 && e < chunkCount
                ? e
                : throw const FormatException('chunks: ungültige Nummer'),
          )
          .toSet();
    }
    throw const FormatException('chunks fehlt');
  }
}
