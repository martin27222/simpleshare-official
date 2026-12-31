// WHAT: Alle Texte der App in Deutsch und Englisch (PLAN D35).
// WHY: von Hand statt gen-l10n, weil der Hintergrund-Abruf die Texte ohne `BuildContext` braucht.
// Der Compiler prüft, dass keine Sprache fehlt.  Texte je Thema in `strings/` (Teile dieser Bibliothek).

import 'package:simpleshare/app/browser_exchange.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/way_details.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/sync/progress.dart';

part 'package:simpleshare/l10n/strings/activity.dart';
part 'package:simpleshare/l10n/strings/devices.dart';
part 'package:simpleshare/l10n/strings/friends.dart';
part 'package:simpleshare/l10n/strings/general.dart';
part 'package:simpleshare/l10n/strings/link_settings.dart';
part 'package:simpleshare/l10n/strings/links.dart';
part 'package:simpleshare/l10n/strings/nearby.dart';
part 'package:simpleshare/l10n/strings/notices.dart';
part 'package:simpleshare/l10n/strings/server.dart';
part 'package:simpleshare/l10n/strings/settings.dart';
part 'package:simpleshare/l10n/strings/settings_wifi.dart';
part 'package:simpleshare/l10n/strings/setup.dart';
part 'package:simpleshare/l10n/strings/start.dart';

/// WHY Englisch zuerst: Flutter nimmt bei unbekannter Systemsprache den ersten Eintrag.
const List<String> supportedLanguages = <String>['en', 'de'];

/// Unbekannte Sprache → Englisch.
Strings stringsForLanguage(String languageCode) => switch (languageCode) {
  'de' => const StringsDe(),
  _ => const StringsEn(),
};

/// Titel und Text einer Benachrichtigung – ohne Inhalt und ohne Dateinamen (PLAN D5).
class NoticeText {
  const NoticeText(this.title, this.body);

  final String title;
  final String body;
}

abstract class Strings
    with
        _General,
        _Setup,
        _Start,
        _Activity,
        _Nearby,
        _Links,
        _Server,
        _LinkSettings,
        _Devices,
        _Friends,
        _SettingsWifi,
        _Settings,
        _Notices {
  const Strings();

  String get appName;
}

class StringsDe extends Strings
    with
        _GeneralDe,
        _SetupDe,
        _StartDe,
        _ActivityDe,
        _NearbyDe,
        _LinksDe,
        _ServerDe,
        _LinkSettingsDe,
        _DevicesDe,
        _FriendsDe,
        _SettingsWifiDe,
        _SettingsDe,
        _NoticesDe {
  const StringsDe();

  @override
  String get appName => 'SimpleShare';
}

class StringsEn extends Strings
    with
        _GeneralEn,
        _SetupEn,
        _StartEn,
        _ActivityEn,
        _NearbyEn,
        _LinksEn,
        _ServerEn,
        _LinkSettingsEn,
        _DevicesEn,
        _FriendsEn,
        _SettingsWifiEn,
        _SettingsEn,
        _NoticesEn {
  const StringsEn();

  @override
  String get appName => 'SimpleShare';
}
