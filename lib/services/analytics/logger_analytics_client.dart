import 'package:flutter/foundation.dart';
import 'analytics_client.dart';

/// Debug console logger implementation of [AnalyticsClient].
/// Logs all events via debugPrint with [Analytics] prefix.
class LoggerAnalyticsClient implements AnalyticsClient {
  void _log(String event, [Map<String, dynamic>? params]) {
    final paramStr = params != null && params.isNotEmpty ? ' $params' : '';
    debugPrint('[Analytics] $event$paramStr');
  }

  @override
  Future<void> trackSignUp({required String method}) async =>
      _log('sign_up', {'method': method});

  @override
  Future<void> trackLogin({required String method}) async =>
      _log('login', {'method': method});

  @override
  Future<void> trackLogout() async => _log('logout');

  @override
  Future<void> trackAccountLink({required String method}) async =>
      _log('account_link', {'method': method});

  @override
  Future<void> setUserId(String? userId) async =>
      _log('set_user_id', {'user_id': userId});

  @override
  Future<void> trackOnboardingComplete() async => _log('onboarding_complete');

  @override
  Future<void> trackTermsAccepted({required String method}) async =>
      _log('terms_accepted', {'method': method});

  @override
  Future<void> trackOnboardingChoice({required String choice}) async =>
      _log('onboarding_choice', {'choice': choice});

  @override
  Future<void> trackGuestConverted({
    required String method,
    required String entry,
  }) async =>
      _log('guest_converted', {'method': method, 'entry': entry});

  @override
  Future<void> setFirstRunFlow(String flow) async =>
      _log('user_property', {'first_run_flow': flow});

  @override
  Future<void> trackScreenView({required String screenName}) async =>
      _log('screen_view', {'screen_name': screenName});

  @override
  Future<void> trackNoteCreated({required String noteType}) async =>
      _log('note_created', {'note_type': noteType});

  @override
  Future<void> trackFirstNoteCreated({required String noteType}) async =>
      _log('first_note_created', {'note_type': noteType});

  @override
  Future<void> trackGuestStarted({required String source}) async =>
      _log('guest_started', {'source': source});

  @override
  Future<void> trackCaptureOpened({required String source}) async =>
      _log('capture_opened', {'source': source});

  @override
  Future<void> trackNoteUpdated({required String noteType}) async =>
      _log('note_updated', {'note_type': noteType});

  @override
  Future<void> trackNoteDeleted({required String noteType}) async =>
      _log('note_deleted', {'note_type': noteType});

  @override
  Future<void> trackNoteArchived({required String noteType}) async =>
      _log('note_archived', {'note_type': noteType});

  @override
  Future<void> trackNoteRestored({required String noteType}) async =>
      _log('note_restored', {'note_type': noteType});

  @override
  Future<void> trackNoteShared() async => _log('note_shared');

  @override
  Future<void> trackNoteExported({required String format}) async =>
      _log('note_exported', {'format': format});

  @override
  Future<void> trackNotePrinted() async => _log('note_printed');

  @override
  Future<void> trackAudioRecorded({required int durationSeconds}) async =>
      _log('audio_recorded', {'duration_seconds': durationSeconds});

  @override
  Future<void> trackOcrPerformed() async => _log('ocr_performed');

  @override
  Future<void> trackDrawingSaved() async => _log('drawing_saved');

  @override
  Future<void> trackFileAttached() async => _log('file_attached');

  @override
  Future<void> trackFolderCreated() async => _log('folder_created');

  @override
  Future<void> trackFolderDeleted() async => _log('folder_deleted');

  @override
  Future<void> trackSearchPerformed({required int queryLength}) async =>
      _log('search_performed',
          {'query_length_bucket': searchLengthBucket(queryLength)});

  @override
  Future<void> trackSortChanged({required String sortBy, required String direction}) async =>
      _log('sort_changed', {'sort_by': sortBy, 'direction': direction});

  @override
  Future<void> trackViewModeChanged({required String viewMode}) async =>
      _log('view_mode_changed', {'view_mode': viewMode});

  @override
  Future<void> trackSubscriptionScreenViewed() async =>
      _log('subscription_screen_viewed');

  @override
  Future<void> trackCheckoutStarted({required String productId}) async =>
      _log('checkout_started', {'product_id': productId});

  @override
  Future<void> trackCheckoutLaunchSucceeded({required String productId}) async =>
      _log('checkout_launch_succeeded', {'product_id': productId});

  @override
  Future<void> trackCheckoutLaunchFailed({
    required String productId,
    required String reason,
  }) async =>
      _log('checkout_launch_failed', {'product_id': productId, 'reason': reason});

  @override
  Future<void> trackCheckoutCancelled({required String productId}) async =>
      _log('checkout_cancelled', {'product_id': productId});

  @override
  Future<void> trackCheckoutPending({required String productId}) async =>
      _log('checkout_pending', {'product_id': productId});

  @override
  Future<void> trackCheckoutError({
    required String productId,
    required String reason,
  }) async =>
      _log('checkout_error', {'product_id': productId, 'reason': reason});

  @override
  Future<void> trackStorePurchaseConfirmed({
    required String productId,
    required String source,
  }) async =>
      _log('store_purchase_confirmed', {'product_id': productId, 'source': source});

  @override
  Future<void> trackPurchaseVerified({
    required String productId,
    required String platform,
    required String source,
  }) async =>
      _log('purchase_verified', {
        'product_id': productId,
        'platform': platform,
        'source': source,
      });

  @override
  Future<void> trackPurchaseProvisionallyGranted({
    required String productId,
    required String platform,
    required String reason,
  }) async =>
      _log('purchase_provisionally_granted', {
        'product_id': productId,
        'platform': platform,
        'reason': reason,
      });

  @override
  Future<void> trackVerificationFailed({
    required String productId,
    required String reason,
  }) async =>
      _log('verification_failed', {'product_id': productId, 'reason': reason});

  @override
  Future<void> trackSyncStarted() async => _log('sync_started');

  @override
  Future<void> trackSyncCompleted() async => _log('sync_completed');

  @override
  Future<void> trackSyncFailed({required String reason}) async =>
      _log('sync_failed', {'reason': reason});

  @override
  Future<void> trackThemeChanged({required String theme}) async =>
      _log('theme_changed', {'theme': theme});

  @override
  Future<void> trackAccentColorChanged({required String colorName}) async =>
      _log('accent_color_changed', {'color_name': colorName});

  @override
  Future<void> trackFontChanged({required String fontFamily}) async =>
      _log('font_changed', {'font_family': fontFamily});

  @override
  Future<void> trackBiometricToggled({required bool enabled}) async =>
      _log('biometric_toggled', {'enabled': enabled});

  @override
  Future<void> trackHighContrastToggled({required bool enabled}) async =>
      _log('high_contrast_toggled', {'enabled': enabled});

  @override
  Future<void> trackNoteRestoredFromTrash() async =>
      _log('note_restored_from_trash');

  @override
  Future<void> trackTrashEmptied() async => _log('trash_emptied');

  @override
  Future<void> trackTodoFilterChanged({required String filter}) async =>
      _log('todo_filter_changed', {'filter': filter});

  @override
  Future<void> trackPremiumGateShown({required String feature}) async =>
      _log('premium_gate_shown', {'feature': feature});

  @override
  Future<void> trackNotificationPromptShown(
          {required String attempt, required String trigger}) async =>
      _log('notification_prompt_shown', {'attempt': attempt, 'trigger': trigger});

  @override
  Future<void> trackNotificationPermissionResult(
          {required bool granted, required String outcome}) async =>
      _log('notification_permission_result',
          {'granted': '$granted', 'outcome': outcome});

  @override
  Future<void> trackReminderPermissionRequested({required bool granted}) async =>
      _log('reminder_permission_requested', {'granted': '$granted'});

  @override
  Future<void> trackReviewPromptRequested({required String notesBucket}) async =>
      _log('review_prompt_requested', {'notes_bucket': notesBucket});

  @override
  Future<void> trackNudgeScheduled({required String trigger}) async =>
      _log('nudge_scheduled', {'trigger': trigger});

  @override
  Future<void> trackWidgetOfferShown({required String trigger}) async =>
      _log('widget_offer_shown', {'trigger': trigger});

  @override
  Future<void> trackWidgetOfferResult({required String outcome}) async =>
      _log('widget_offer_result', {'outcome': outcome});

  @override
  Future<void> trackSecondNoteCreated(
          {required String hoursSinceFirstBucket}) async =>
      _log('second_note_created',
          {'hours_since_first_bucket': hoursSinceFirstBucket});

  @override
  Future<void> trackAppReturn({required String dayBucket}) async =>
      _log('app_return', {'day_bucket': dayBucket});

  @override
  Future<void> trackRestorePurchaseInitiated() async =>
      _log('restore_purchase_initiated');

  @override
  Future<void> trackFolderRenamed() async => _log('folder_renamed');
}
