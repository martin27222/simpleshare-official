// WHAT: Upload-Konto für „Link für andere" (PLAN_PUBLIC_LINKS L1, PLAN D41), getrennt von der Identität.
// WHY: getrennt: die Link-Website liegt bei Fastmail, auch wenn die Gruppe umzieht; eine Änderung braucht keinen Neustart des Knotens.

import 'dart:convert';

import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/store/secret_store.dart';

const String _secretKey = 'linkaccount';

/// Gespeichertes Link-Konto.  Fehlt es, ist das ein Fehler: [ensureLinkAccount] legt es an.
Future<WebDavAccount> loadLinkAccount(SecretStore secrets) async {
  final String stored = await secrets.read(_secretKey) ?? (throw StateError('Link-Konto fehlt'));
  final Object? json = jsonDecode(stored);
  if (json is! Map<String, Object?>) {
    throw const FormatException('Link-Konto: kein JSON-Objekt');
  }
  return WebDavAccount.fromJson(json);
}

Future<void> saveLinkAccount(SecretStore secrets, WebDavAccount account) =>
    secrets.write(_secretKey, jsonEncode(account.toJson()));

/// Legt das Link-Konto an, wenn es fehlt: dann gilt das Gruppen-Konto.
/// WHY: bei Fastmail liegt die Website unter dem Gruppen-Konto; Stände vor D41 kannten nur dieses.
Future<void> ensureLinkAccount(SecretStore secrets, Identity identity) async {
  // WHY ohne Konto nicht: Links brauchen ein echtes WebDAV-Konto (Fastmail-Website).
  if (!identity.localOnly && await secrets.read(_secretKey) == null) {
    await saveLinkAccount(secrets, identity.account);
  }
}
