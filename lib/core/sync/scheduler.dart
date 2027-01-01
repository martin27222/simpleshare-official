// WHAT: Wann abgerufen wird (PLAN D10) und wann der Tagescheck fällig ist (PLAN D18).
// WHY: reine Funktionen: die Plattform stellt nur Timer; die Regel steht hier und ist testbar.

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/models.dart';

/// Wählbare Intervalle in Minuten (zusätzlich „Aus").
List<int> pollMinuteChoices(DevicePlatform platform) => switch (platform) {
  DevicePlatform.android => config.androidBackgroundPollMinutes,
  DevicePlatform.macos ||
  DevicePlatform.linux ||
  DevicePlatform.windows => config.desktopPollMinutes,
};

/// Abstand bis zum nächsten Abruf.  `null` = kein Timer (Einstellung „Aus").
/// [appOpen]: App bzw. Fenster/Menü ist sichtbar.  [intervalMinutes]: Einstellung, `null` = Aus.
/// Unabhängig davon ruft die Plattform beim Öffnen, nach dem Aufwachen und beim
/// Profilstart sofort ab.
Duration? pollDelay({
  required DevicePlatform platform,
  required bool appOpen,
  required int? intervalMinutes,
}) {
  if (intervalMinutes != null && !pollMinuteChoices(platform).contains(intervalMinutes)) {
    throw ArgumentError.value(intervalMinutes, 'intervalMinutes', 'kein wählbares Intervall');
  }
  if (platform == DevicePlatform.android && appOpen) {
    return config.androidForegroundPoll;
  }
  return intervalMinutes == null ? null : Duration(minutes: intervalMinutes);
}

/// Tagescheck: höchstens einmal je Tag, ausgelöst durch App-Aktivität.
bool dailyCheckDue({required DateTime? lastCheck, required DateTime now}) =>
    lastCheck == null || now.difference(lastCheck) >= config.dailyCheckInterval;
