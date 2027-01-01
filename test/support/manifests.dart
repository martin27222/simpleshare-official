// WHAT: Testbaustein: Manifest mit wählbarer Art, Name und Größe, sonst Zufallswerten.
// WHY: Regeltests der Zustellung brauchen viele Manifeste; eine Stelle statt Kopien je Testdatei.

import 'dart:typed_data';

import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/models.dart';

Manifest manifest({
  ItemKind kind = ItemKind.file,
  bool clipboard = false,
  String name = 'bericht.pdf',
  String mime = 'application/pdf',
  int size = 10,
  String? batchId,
}) => Manifest(
  itemId: randomId(),
  sender: randomId(),
  recipients: <String>[randomId()],
  createdAt: DateTime.utc(2026, 12, 3),
  kind: kind,
  clipboard: clipboard,
  ttlSec: null,
  batchId: batchId,
  name: name,
  mime: mime,
  size: size,
  sha256: Uint8List(32),
  chunkSize: 1024,
  chunkCount: Manifest.chunkCountFor(size, 1024),
  dek: Uint8List(32),
);
