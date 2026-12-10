import 'package:shared_preferences/shared_preferences.dart';

import 'notification_service.dart';

/// The come-back reminder: one local notification at 10:00 two days after
/// the person last opened Pinpoint. It says nothing about their notes.
///
/// **Opt-in, from Settings only (Dec 2026).** It used to be a switch on the
/// notification sheet that followed the second note, on by default in 4.4.2.
/// The sheet is gone; the reminder is off unless the person turns it on in
/// Settings ([enabledKey]).
///
/// While it is on, every start of the home shell moves it to two days from
/// then ([refresh]), so it fires once after two days away and never repeats
/// while they stay away. Off cancels it.
class ComeBackNudge {
  ComeBackNudge._();

  static const int notificationId = 970001;
  static const String scheduledAtKey = 'come_back_nudge_scheduled_at_ms';

  /// Set by the Settings switch. Absent means off.
  static const String enabledKey = 'come_back_nudge_enabled';

  /// For a nudge scheduled by the 4.4.x sheet (one-off, nothing in
  /// [enabledKey]): opening the app this long after asking counts as coming
  /// back, and drops it.
  static const Duration returnedAfter = Duration(hours: 12);

  /// 10:00 local time, two days after [now].
  static DateTime fireTime(DateTime now) =>
      DateTime(now.year, now.month, now.day + 2, 10);

  static bool hasReturned(DateTime scheduledAt, DateTime now) =>
      now.difference(scheduledAt) >= returnedAfter;

  static Future<bool> isEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(enabledKey) ?? false;

  /// The Settings switch. On schedules the reminder now; off cancels it.
  static Future<void> setEnabled(
    bool enabled, {
    required String title,
    required String body,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, enabled);
    if (enabled) {
      await schedule(title: title, body: body);
    } else {
      await prefs.remove(scheduledAtKey);
      await NotificationService.cancelNotification(notificationId);
    }
  }

  static Future<void> schedule({
    required String title,
    required String body,
  }) async {
    final now = DateTime.now();
    await NotificationService.scheduleNudgeNotification(
      id: notificationId,
      title: title,
      body: body,
      when: fireTime(now),
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(scheduledAtKey, now.millisecondsSinceEpoch);
  }

  /// Runs each time the home shell starts: moves an enabled reminder two days
  /// out from now, or drops a one-off one from the old sheet once the person
  /// has come back.
  static Future<void> refresh({
    required String title,
    required String body,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(enabledKey) ?? false) {
      await schedule(title: title, body: body);
      return;
    }
    final ms = prefs.getInt(scheduledAtKey);
    if (ms == null) return;
    final scheduledAt = DateTime.fromMillisecondsSinceEpoch(ms);
    if (!hasReturned(scheduledAt, DateTime.now())) return;
    await prefs.remove(scheduledAtKey);
    await NotificationService.cancelNotification(notificationId);
  }
}
