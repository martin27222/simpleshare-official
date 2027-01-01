// WHAT: Texte: Freunde (PLAN D45) – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Friends {
  // --- Freunde (PLAN D45) ---
  String get friends;
  String get friendAdd;
  String get noFriends;
  String get noFriendsToSend;
  String get friendsNearby;
  String get noFriendOnline;
  String get acceptItem;
  String get declineItem;
  String get alwaysAccept;
  String get alwaysAcceptHint;
  String get waitsForAccept;
  String friendAsks(String sender, ItemKind kind, String size);
  String pairHowTo(String ownName);
  String get pairUnavailable;
  String get pairExpired;
  String get pairReopen;
  String get pairSearch;
  String get pairNearby;
  String get pairNoneNearby;
  String pairFailed(String name);
  String get pairCompare;
  String get pairWordsLabel;
  String get pairMatch;
  String get pairNoMatch;
  String friendAdded(String name);
  String get friendRename;
  String get friendRemove;
  String friendRemoved(String name);
  String get friendNameLabel;
  String get friendNameInvalid;
  String get friendSave;
  String platformName(DevicePlatform platform);
}

mixin _FriendsDe on Strings {
  @override
  String get friends => 'Freunde';
  @override
  String get friendAdd => 'Freund hinzufügen';
  @override
  String get noFriends => 'Noch keine Freunde.';
  @override
  String get noFriendsToSend => 'Noch keine Freunde – hinzufügen unter „Geräte“.';
  @override
  String get friendsNearby => 'Freunde / In der Nähe';
  @override
  String get noFriendOnline => 'Gerade ist kein Freund in der Nähe.';
  @override
  String get acceptItem => 'Annehmen';
  @override
  String get declineItem => 'Ablehnen';
  @override
  String get alwaysAccept => 'Immer annehmen';
  @override
  String get alwaysAcceptHint => 'Elemente dieses Freundes ohne Rückfrage speichern';
  @override
  String get waitsForAccept => 'Wartet auf „Annehmen“';
  @override
  String friendAsks(String sender, ItemKind kind, String size) =>
      '${sender.isEmpty ? 'Ein Freund' : sender} schickt: ${this.kind(kind, clipboard: false)} ($size)';
  @override
  String pairHowTo(String ownName) =>
      'Beide öffnen „Freund hinzufügen“ im selben WLAN oder Hotspot.  Dieses Gerät heißt '
      '„$ownName“.';
  @override
  String get pairUnavailable =>
      'Kein WLAN oder „Direkt empfangen“ ist aus (Einstellungen).  Ohne geht Koppeln nicht.';
  @override
  String get pairExpired => 'Zeit abgelaufen.  Andere finden dieses Gerät gerade nicht.';
  @override
  String get pairReopen => 'Weiter suchen';
  @override
  String get pairSearch => 'Jetzt suchen';
  @override
  String get pairNearby => 'In der Nähe';
  @override
  String get pairNoneNearby => 'Noch niemand gefunden.  Die Suche läuft weiter.';
  @override
  String pairFailed(String name) =>
      'Koppeln mit „$name“ hat nicht geklappt.  Ist dort „Freund hinzufügen“ noch offen?';
  @override
  String get pairCompare => 'Stehen auf beiden Geräten dieselben Wörter?';
  @override
  String get pairWordsLabel => 'Prüfwörter';
  @override
  String get pairMatch => 'Stimmt überein';
  @override
  String get pairNoMatch => 'Stimmt nicht';
  @override
  String friendAdded(String name) => '„$name“ ist jetzt ein Freund.';
  @override
  String get friendRename => 'Umbenennen';
  @override
  String get friendRemove => 'Entfernen';
  @override
  String friendRemoved(String name) => '„$name“ entfernt.  Das Gerät erfährt davon nichts.';
  @override
  String get friendNameLabel => 'Name';
  @override
  String get friendNameInvalid => 'Name fehlt oder ist länger als 64 Zeichen.';
  @override
  String get friendSave => 'Speichern';
  @override
  String platformName(DevicePlatform platform) => switch (platform) {
    DevicePlatform.android => 'Android',
    DevicePlatform.macos => 'macOS',
    DevicePlatform.linux => 'Linux',
    DevicePlatform.windows => 'Windows',
  };
}

mixin _FriendsEn on Strings {
  @override
  String get friends => 'Friends';
  @override
  String get friendAdd => 'Add friend';
  @override
  String get noFriends => 'No friends yet.';
  @override
  String get noFriendsToSend => 'No friends yet – add them under “Devices”.';
  @override
  String get friendsNearby => 'Friends / nearby';
  @override
  String get noFriendOnline => 'No friend is nearby right now.';
  @override
  String get acceptItem => 'Accept';
  @override
  String get declineItem => 'Decline';
  @override
  String get alwaysAccept => 'Always accept';
  @override
  String get alwaysAcceptHint => 'Save items from this friend without asking';
  @override
  String get waitsForAccept => 'Waiting for “Accept”';
  @override
  String friendAsks(String sender, ItemKind kind, String size) =>
      '${sender.isEmpty ? 'A friend' : sender} sends: ${this.kind(kind, clipboard: false)} ($size)';
  @override
  String pairHowTo(String ownName) =>
      'Both open "Add friend" on the same Wi-Fi or hotspot.  This device is called "$ownName".';
  @override
  String get pairUnavailable =>
      'No Wi-Fi, or "Receive directly" is off (Settings).  Pairing needs it.';
  @override
  String get pairExpired => 'Time is up.  Others cannot find this device right now.';
  @override
  String get pairReopen => 'Keep searching';
  @override
  String get pairSearch => 'Search now';
  @override
  String get pairNearby => 'Nearby';
  @override
  String get pairNoneNearby => 'Nobody found yet.  Still searching.';
  @override
  String pairFailed(String name) =>
      'Pairing with "$name" did not work.  Is "Add friend" still open there?';
  @override
  String get pairCompare => 'Do both devices show the same words?';
  @override
  String get pairWordsLabel => 'Check words';
  @override
  String get pairMatch => 'They match';
  @override
  String get pairNoMatch => 'They differ';
  @override
  String friendAdded(String name) => '"$name" is now a friend.';
  @override
  String get friendRename => 'Rename';
  @override
  String get friendRemove => 'Remove';
  @override
  String friendRemoved(String name) => '"$name" removed.  That device is not told.';
  @override
  String get friendNameLabel => 'Name';
  @override
  String get friendNameInvalid => 'Name is missing or longer than 64 characters.';
  @override
  String get friendSave => 'Save';
  @override
  String platformName(DevicePlatform platform) => switch (platform) {
    DevicePlatform.android => 'Android',
    DevicePlatform.macos => 'macOS',
    DevicePlatform.linux => 'Linux',
    DevicePlatform.windows => 'Windows',
  };
}
