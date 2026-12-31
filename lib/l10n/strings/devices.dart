// WHAT: Texte: Geräte – Deklaration, Deutsch, Englisch.
// WHY: ein Thema je Datei hält jede Datei unter 400 Zeilen; beide Sprachen stehen nebeneinander.

part of 'package:simpleshare/l10n/strings.dart';

mixin _Devices {
  // --- Geräte ---
  String get thisDevice;
  String get checkAll;
  String get checkWay;
  String get wifi;
  String get tailnet;
  String get webdav;
  String statusLine(String way, {required bool? ok, required String? time});
  String wayTitle(String way, String device);
  String get currentAddress;
  String get noAddress;
  String get knownAddresses;
  String get fixedTag;
  String confirmedLine(String? time);
  String checkLine({required bool? ok, required String? time});
  String get ownAddresses;
  String get addAddress;
  String get addressHintLan;
  String get addressHintTailnet;
  String addressAdded(String ip);
  String rangeFound(String ip);
  String rangeEmpty(String prefix);
  String addressRejected(RejectReason reason);
  String get webdavShared;
  String presenceLine(String? time);
  String deviceBlocked(String name);
  String get pendingDevices;
}

mixin _DevicesDe on Strings {
  @override
  String get thisDevice => 'dieses Gerät';
  @override
  String get checkAll => 'Alle Verbindungen prüfen';
  @override
  String get checkWay => 'Prüfen';
  @override
  String get wifi => 'WLAN';
  @override
  String get tailnet => 'Tailnet';
  @override
  String get webdav => 'WebDAV';
  @override
  String statusLine(String way, {required bool? ok, required String? time}) => switch (ok) {
    null => '$way: nicht geprüft',
    true => '$way: erreichbar ($time)',
    false => '$way: nicht erreichbar ($time)',
  };
  @override
  String wayTitle(String way, String device) => '$way – $device';
  @override
  String get currentAddress => 'Aktuelle Adresse';
  @override
  String get noAddress => 'keine';
  @override
  String get knownAddresses => 'Gemerkte Adressen';
  @override
  String get fixedTag => 'fest';
  @override
  String confirmedLine(String? time) => time == null ? 'nie bestätigt' : 'zuletzt bestätigt: $time';
  @override
  String checkLine({required bool? ok, required String? time}) => switch (ok) {
    null => 'seit App-Start nicht geprüft',
    true => 'Prüfung ok ($time)',
    false => 'Prüfung gescheitert ($time)',
  };
  @override
  String get ownAddresses => 'Adressen dieses Geräts';
  @override
  String get addAddress => 'Adresse eingeben';
  @override
  String get addressHintLan => 'z. B. 192.168.1.20, oder 192.168.1.* (sucht alle 254)';
  @override
  String get addressHintTailnet => 'z. B. 100.64.0.5 (steht in der Tailscale-App)';
  @override
  String addressAdded(String ip) => '$ip als feste Adresse eingetragen';
  @override
  String rangeFound(String ip) => 'Gefunden: $ip';
  @override
  String rangeEmpty(String prefix) => 'In $prefix.* nicht gefunden';
  @override
  String addressRejected(RejectReason reason) => switch (reason) {
    RejectReason.invalid => 'Keine private IPv4-Adresse',
    RejectReason.otherWay => 'Adresse gehört zum anderen Weg (Tailnet = 100.64.x.x – 100.127.x.x)',
    RejectReason.noRangeOnTailnet => '* nur im WLAN; Tailnet-Adressen sind fest',
  };
  @override
  String get webdavShared => 'Der Abruf gilt für alle Geräte gemeinsam.';
  @override
  String presenceLine(String? time) =>
      'Adressbuch-Eintrag des Geräts: ${time ?? 'noch keiner gelesen'}';
  @override
  String deviceBlocked(String name) =>
      '„$name" gesperrt.  Das Gerät bekommt nichts mehr.  Danach dessen App-Passwort bei '
      'Fastmail löschen.';
  @override
  String get pendingDevices => 'Wartet auf Zulassung';
}

mixin _DevicesEn on Strings {
  @override
  String get thisDevice => 'this device';
  @override
  String get checkAll => 'Check all connections';
  @override
  String get checkWay => 'Check';
  @override
  String get wifi => 'Wi-Fi';
  @override
  String get tailnet => 'Tailnet';
  @override
  String get webdav => 'WebDAV';
  @override
  String statusLine(String way, {required bool? ok, required String? time}) => switch (ok) {
    null => '$way: not checked',
    true => '$way: reachable ($time)',
    false => '$way: not reachable ($time)',
  };
  @override
  String wayTitle(String way, String device) => '$way – $device';
  @override
  String get currentAddress => 'Current address';
  @override
  String get noAddress => 'none';
  @override
  String get knownAddresses => 'Remembered addresses';
  @override
  String get fixedTag => 'fixed';
  @override
  String confirmedLine(String? time) => time == null ? 'never confirmed' : 'last confirmed: $time';
  @override
  String checkLine({required bool? ok, required String? time}) => switch (ok) {
    null => 'not checked since app start',
    true => 'check ok ($time)',
    false => 'check failed ($time)',
  };
  @override
  String get ownAddresses => 'Addresses of this device';
  @override
  String get addAddress => 'Enter address';
  @override
  String get addressHintLan => 'e.g. 192.168.1.20, or 192.168.1.* (searches all 254)';
  @override
  String get addressHintTailnet => 'e.g. 100.64.0.5 (shown in the Tailscale app)';
  @override
  String addressAdded(String ip) => '$ip added as fixed address';
  @override
  String rangeFound(String ip) => 'Found: $ip';
  @override
  String rangeEmpty(String prefix) => 'Not found in $prefix.*';
  @override
  String addressRejected(RejectReason reason) => switch (reason) {
    RejectReason.invalid => 'Not a private IPv4 address',
    RejectReason.otherWay =>
      'Address belongs to the other way (Tailnet = 100.64.x.x – 100.127.x.x)',
    RejectReason.noRangeOnTailnet => '* only on Wi-Fi; Tailnet addresses are fixed',
  };
  @override
  String get webdavShared => 'Fetching is shared by all devices.';
  @override
  String presenceLine(String? time) =>
      'Address book entry of the device: ${time ?? 'none read yet'}';
  @override
  String deviceBlocked(String name) =>
      '"$name" blocked.  The device gets nothing any more.  Afterwards delete its app password '
      'at Fastmail.';
  @override
  String get pendingDevices => 'Waiting for approval';
}
