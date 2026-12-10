import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../service_locators/init_service_locators.dart';
import '../../services/analytics/analytics_facade.dart';
import '../../services/notification_service.dart';

/// Asking for notification permission, only ever because the person did
/// something that needs it.
///
/// **No automatic ask (Dec 2026).** 4.4.0 to 4.4.2 opened a "Turn on
/// notifications" sheet after the second saved note. In its first week it got
/// no opt-ins in 9 showings, and the owner decided notifications are a feature
/// people choose, not something to put in front of them. There are two ways
/// in now, both started by the person:
///
/// - **A reminder** ([requestForReminder]): picking a reminder time asks the
///   system straight away, in context.
/// - **Settings** ([enableFromSettings]): the Notifications row, and the
///   come-back reminder switch under it.
class NotificationPrompt {
  NotificationPrompt._();

  /// Set once the system has been asked (or, before Dec 2026, once the sheet
  /// was answered for good). Only tells a first ask from a repeat in
  /// analytics.
  static const String askedKey = 'notification_permission_requested';

  /// Settings, with notifications off: asks the system, or opens the app's
  /// system settings page where the system will not ask again (permission
  /// permanently denied, or [useSystemSettings] because asking already came
  /// back empty on this visit). Returns whether notifications are on now.
  ///
  /// [trigger] is the analytics `trigger`: `settings` for the Notifications
  /// row, `settings_nudge` for the come-back reminder switch.
  static Future<bool> enableFromSettings({
    String trigger = 'settings',
    bool useSystemSettings = false,
    Future<bool> Function()? permanentlyDenied,
    Future<bool> Function()? request,
    Future<void> Function()? openSystemSettings,
    AnalyticsFacade? analytics,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final attempt = (prefs.getBool(askedKey) ?? false) ? 'reask' : 'first';
      await prefs.setBool(askedKey, true);
      analytics ??= getIt<AnalyticsFacade>();
      analytics.trackNotificationPromptShown(
          attempt: attempt, trigger: trigger);

      if (useSystemSettings ||
          await (permanentlyDenied ??
              () => Permission.notification.isPermanentlyDenied)()) {
        await (openSystemSettings ?? openAppSettings)();
        analytics.trackNotificationPermissionResult(
            granted: false, outcome: 'system_settings');
        return false;
      }

      final granted = await (request ??
          NotificationService.requestBasicNotificationPermission)();
      analytics.trackNotificationPermissionResult(
          granted: granted, outcome: 'enabled');
      return granted;
    } catch (e) {
      debugPrint('❌ Error turning on notifications from Settings: $e');
      return false;
    }
  }

  /// Setting a reminder: if notifications are off, ask the system right
  /// away, in context. Returns whether notifications are on afterwards.
  static Future<bool> requestForReminder({
    Future<bool> Function()? areEnabled,
    Future<bool> Function()? request,
    AnalyticsFacade? analytics,
  }) async {
    try {
      if (await (areEnabled ?? NotificationService.areNotificationsEnabled)()) {
        return true;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(askedKey, true);
      final granted = await (request ??
          NotificationService.requestBasicNotificationPermission)();
      (analytics ?? getIt<AnalyticsFacade>())
          .trackReminderPermissionRequested(granted: granted);
      return granted;
    } catch (e) {
      debugPrint(
          '❌ Error requesting notification permission for a reminder: $e');
      return false;
    }
  }
}
