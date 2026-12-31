// WHAT: Entscheidet, welchen Geräten vertraut wird (PLAN D3, PROTOCOL §5 „Geräte").
// WHY: eigenes Modul ohne Netz und Platte: die sicherheitskritische Regel ist für sich testbar.  Grundsatz: ein Schlüssel, der einmal einer ID zugeordnet ist, wird nie ersetzt.

import 'dart:typed_data';

import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';

class TrustEvaluation {
  const TrustEvaluation({
    required this.adopt,
    required this.pending,
    required this.conflicts,
    required this.selfApproved,
  });

  /// Neu zu übernehmen: von einem vertrauten Gerät gültig zugelassen.
  final List<DeviceRecord> adopt;

  /// Warten auf „zulassen?" durch den Nutzer.
  final List<DeviceRecord> pending;

  /// Einträge, die eine vertraute ID mit einem ANDEREN Schlüssel belegen wollen.
  /// Werden ignoriert (möglicher Versuch, sich als dieses Gerät auszugeben).
  final List<DeviceRecord> conflicts;

  /// Der eigene Eintrag auf dem Server trägt eine gültige Zulassung.
  final bool selfApproved;
}

Future<bool> _approvalValid(DeviceRecord record, Map<String, Uint8List> keys) async {
  final String? approver = record.approvedBy;
  final Uint8List? signature = record.approvalSig;
  final Uint8List? approverKey = keys[approver];
  if (approver == null || signature == null || approverKey == null) {
    return false;
  }
  return verifySignature(
    publicKey: approverKey,
    message: approvalMessage(record.id, record.publicKey),
    signature: signature,
  );
}

/// Übernimmt alle Einträge, die über eine Kette gültiger Zulassungen an [keys] hängen.
/// Ergänzt [keys] und liefert die übernommenen Einträge.
Future<List<DeviceRecord>> _adoptApproved(
  List<DeviceRecord> candidates,
  Map<String, Uint8List> keys,
) async {
  final List<DeviceRecord> open = List<DeviceRecord>.of(candidates);
  final List<DeviceRecord> adopted = <DeviceRecord>[];
  bool progress = true;
  while (progress) {
    progress = false;
    for (final DeviceRecord record in List<DeviceRecord>.of(open)) {
      // WHY `approvedBy != id`: sich selbst zulassen darf nur das erste Gerät (s. Beitritt).
      if (record.approvedBy != record.id && await _approvalValid(record, keys)) {
        keys[record.id] = record.publicKey;
        adopted.add(record);
        open.remove(record);
        progress = true;
      }
    }
  }
  return adopted;
}

/// Laufender Betrieb: [trustedKeys] sind die lokal fest zugeordneten Schlüssel (inkl. eigenem).
Future<TrustEvaluation> evaluateTrust({
  required String selfId,
  required Map<String, Uint8List> trustedKeys,
  required Set<String> blocked,
  required List<DeviceRecord> records,
}) async {
  final Map<String, Uint8List> keys = Map<String, Uint8List>.of(trustedKeys);
  final List<DeviceRecord> conflicts = records.where((DeviceRecord r) {
    final Uint8List? known = keys[r.id];
    return known != null && !constantTimeEquals(known, r.publicKey);
  }).toList();
  final List<DeviceRecord> candidates = records
      .where((DeviceRecord r) => !keys.containsKey(r.id) && !blocked.contains(r.id))
      .toList();
  final List<DeviceRecord> adopted = await _adoptApproved(candidates, keys);
  final DeviceRecord? own = records
      .where((DeviceRecord r) => r.id == selfId && !conflicts.contains(r))
      .firstOrNull;
  return TrustEvaluation(
    adopt: adopted,
    pending: candidates.where((DeviceRecord r) => !adopted.contains(r)).toList(),
    conflicts: conflicts,
    selfApproved: own != null && await _approvalValid(own, keys),
  );
}

class JoinEvaluation {
  const JoinEvaluation({required this.trusted, required this.pending});

  /// Geräteliste, die dem Nutzer beim Beitritt zur Kontrolle gezeigt wird.
  final List<DeviceRecord> trusted;

  /// Noch von niemandem zugelassen (z. B. ein zweites neues Gerät).
  final List<DeviceRecord> pending;
}

/// Beitritt: das neue Gerät hat noch keinen Anker.  Es vertraut den Einträgen, die sich
/// selbst zugelassen haben (erstes Gerät der Gruppe), und allen, die daran hängen.
/// WHY reicht das: nur wer den Gruppenschlüssel hat, kann überhaupt Einträge schreiben;
/// der Nutzer bestätigt die angezeigte Liste (PROTOCOL §5).
Future<JoinEvaluation> evaluateJoinList(List<DeviceRecord> records) async {
  final Map<String, Uint8List> keys = <String, Uint8List>{};
  final List<DeviceRecord> roots = <DeviceRecord>[];
  for (final DeviceRecord record in records) {
    final bool selfApproved =
        record.approvedBy == record.id &&
        await _approvalValid(record, <String, Uint8List>{record.id: record.publicKey});
    if (selfApproved) {
      roots.add(record);
    }
  }
  for (final DeviceRecord root in roots) {
    keys[root.id] = root.publicKey;
  }
  final List<DeviceRecord> others = records.where((DeviceRecord r) => !roots.contains(r)).toList();
  final List<DeviceRecord> adopted = await _adoptApproved(others, keys);
  return JoinEvaluation(
    trusted: <DeviceRecord>[...roots, ...adopted],
    pending: others.where((DeviceRecord r) => !adopted.contains(r)).toList(),
  );
}
