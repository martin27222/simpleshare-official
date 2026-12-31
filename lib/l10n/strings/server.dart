// WHAT: Texte: Server-Umzug (PLAN D41) – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Server {
  String get serverSection;
  String serverCurrent(String host);
  String get moveServer;
  String get moveExplain;
  String get moveStart;
  String get followTitle;
  String followExplain(String host);
  String get followStart;
  String movedBanner(String host);
  String moveDone(String host);
  String get errMoveSame;
  String get errMoveAlreadyMoved;
  String get errMoveNotApproved;
  String get errMoveForeign;
  String get errMoveNoGroup;
  String errMoveOpenItems(int count);
  String errMoveOutbox(int count);
  String errMoveCopy(String path);
}

mixin _ServerDe on Strings {
  @override
  String get serverSection => 'Server der Gruppe';
  @override
  String serverCurrent(String host) => 'Liegt auf $host';
  @override
  String get moveServer => 'Server umziehen';
  @override
  String get moveExplain =>
      'Kopiert Gruppe und Geräteliste auf den neuen Server und wechselt dorthin.  Die anderen '
      'Geräte sehen danach einen Hinweis und geben dort ihr eigenes Login ein.  Sendungen werden '
      'nicht kopiert: vorher zustellen lassen.  Den alten Server erst leeren, wenn alle Geräte '
      'gewechselt haben.';
  @override
  String get moveStart => 'Umziehen';
  @override
  String get followTitle => 'Server wechseln';
  @override
  String followExplain(String host) =>
      'Die Gruppe ist nach $host umgezogen.  Login für diesen Server eingeben.';
  @override
  String get followStart => 'Wechseln';
  @override
  String movedBanner(String host) => 'Die Gruppe ist nach $host umgezogen.';
  @override
  String moveDone(String host) => 'Die Gruppe liegt jetzt auf $host.';
  @override
  String get errMoveSame => 'Das ist der Server, auf dem die Gruppe schon liegt.';
  @override
  String get errMoveAlreadyMoved =>
      'Die Gruppe ist von hier schon umgezogen.  Dem Hinweis auf dem Startbildschirm folgen.';
  @override
  String get errMoveNotApproved => 'Dieses Gerät ist noch nicht zugelassen.';
  @override
  String get errMoveForeign => 'Auf diesem Server liegt eine andere Gruppe.';
  @override
  String get errMoveNoGroup => 'Auf diesem Server liegt die Gruppe (noch) nicht.';
  @override
  String errMoveOpenItems(int count) =>
      'Auf dem alten Server liegen noch $count Sendungen.  Nach Zustellung oder Fristende erneut '
      'versuchen.';
  @override
  String errMoveOutbox(int count) =>
      'Noch $count eigene Sendungen offen.  Erst zustellen lassen oder abbrechen.';
  @override
  String errMoveCopy(String path) =>
      'Kopie unvollständig ($path).  Nichts umgestellt; erneut versuchen.';
}

mixin _ServerEn on Strings {
  @override
  String get serverSection => 'Group server';
  @override
  String serverCurrent(String host) => 'Stored on $host';
  @override
  String get moveServer => 'Move server';
  @override
  String get moveExplain =>
      'Copies group and device list to the new server and switches there.  The other devices '
      'then see a notice and enter their own login there.  Transfers are not copied: let them '
      'be delivered first.  Empty the old server only after all devices have switched.';
  @override
  String get moveStart => 'Move';
  @override
  String get followTitle => 'Switch server';
  @override
  String followExplain(String host) =>
      'The group has moved to $host.  Enter the login for this server.';
  @override
  String get followStart => 'Switch';
  @override
  String movedBanner(String host) => 'The group has moved to $host.';
  @override
  String moveDone(String host) => 'The group is now stored on $host.';
  @override
  String get errMoveSame => 'The group is already stored on this server.';
  @override
  String get errMoveAlreadyMoved =>
      'The group has already moved away from here.  Follow the notice on the home screen.';
  @override
  String get errMoveNotApproved => 'This device is not approved yet.';
  @override
  String get errMoveForeign => 'Another group is stored on this server.';
  @override
  String get errMoveNoGroup => 'The group is not (yet) stored on this server.';
  @override
  String errMoveOpenItems(int count) =>
      '$count transfers are still on the old server.  Try again after delivery or expiry.';
  @override
  String errMoveOutbox(int count) =>
      '$count own transfers still open.  Let them be delivered or cancel them first.';
  @override
  String errMoveCopy(String path) => 'Copy incomplete ($path).  Nothing switched; try again.';
}
