// WHAT: Fehler als Text für den Nutzer (UX E1, E3): Eingabefehler sagen, was zu ändern ist; jeder andere Fehler bekommt einen Alltagstext mit Fehlernummer, die Technik geht ins Fehlerprotokoll.
// WHY: eine Zuordnung für alle Bildschirme: dieselbe Ausnahme heißt überall gleich, und nur hier wird entschieden, was als Eingabefehler zählt.

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/server_move.dart';
import 'package:simpleshare/core/webdav/client.dart';
import 'package:simpleshare/l10n/strings.dart';

/// Text für einen Fehler, den der Nutzer beheben kann; `null` = echter Fehler.
/// WHY Netz und Login hier: Ursache ist fast immer eine Eingabe (Adresse, Passwort) oder ein
/// fehlendes Netz – kein Programmfehler, den eine Nummer aufklären müsste.
String? mistakeText(Strings s, Object error) => switch (error) {
  GroupExistsException() => s.errGroupExists,
  NoGroupException() => s.errNoGroup,
  CodeFormatException(:final GroupCodeCheck check) => s.errCodeForm(
    check.wordCount,
    config.groupCodeWords,
    check.unknownPositions,
  ),
  WrongCodeException() => s.errWrongCode,
  GroupUnreadableException() => s.errGroupUnreadable,
  WebDavAuthException() => s.errAuth,
  WebDavNetworkException() => s.errNetwork,
  MoveBadUrl() => s.urlInvalid,
  MoveSameServer() => s.errMoveSame,
  MoveAlreadyMoved() => s.errMoveAlreadyMoved,
  MoveNotApproved() => s.errMoveNotApproved,
  MoveForeignGroup() => s.errMoveForeign,
  MoveNoGroup() => s.errMoveNoGroup,
  MoveOpenItems(:final int count) => s.errMoveOpenItems(count),
  MoveOutboxNotEmpty(:final int count) => s.errMoveOutbox(count),
  MoveCopyIncomplete(:final String path) => s.errMoveCopy(path),
  _ => null,
};

/// Meldung für [error]: Eingabefehler ohne Nummer und ohne Eintrag (E3), sonst Alltagstext mit
/// Fehlernummer; der Eintrag im Protokoll trägt dieselbe Nummer (E1).
String problemText(Strings s, Object error, StackTrace stack, {required String flow}) =>
    mistakeText(s, error) ?? s.failedWithCode(ErrorLog.record(error, stack, flow: flow));
