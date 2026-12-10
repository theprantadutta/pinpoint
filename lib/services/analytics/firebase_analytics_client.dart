import 'package:firebase_analytics/firebase_analytics.dart';
import 'analytics_client.dart';

/// Firebase Analytics SDK implementation of [AnalyticsClient].
class FirebaseAnalyticsClient implements AnalyticsClient {
  final FirebaseAnalytics _analytics = FirebaseAnalytics.instance;

  FirebaseAnalytics get instance => _analytics;

  @override
  Future<void> trackSignUp({required String method}) =>
      _analytics.logSignUp(signUpMethod: method);

  @override
  Future<void> trackLogin({required String method}) =>
      _analytics.logLogin(loginMethod: method);

  @override
  Future<void> trackLogout() =>
      _analytics.logEvent(name: 'logout');

  @override
  Future<void> trackAccountLink({required String method}) =>
      _analytics.logEvent(name: 'account_link', parameters: {'method': method});

  @override
  Future<void> setUserId(String? userId) =>
      _analytics.setUserId(id: userId);

  @override
  Future<void> trackOnboardingComplete() =>
      _analytics.logEvent(name: 'onboarding_complete');

  @override
  Future<void> trackTermsAccepted({required String method}) =>
      _analytics.logEvent(
          name: 'terms_accepted', parameters: {'method': method});

  @override
  Future<void> trackOnboardingChoice({required String choice}) =>
      _analytics.logEvent(
          name: 'onboarding_choice', parameters: {'choice': choice});

  @override
  Future<void> trackGuestConverted({
    required String method,
    required String entry,
  }) =>
      _analytics.logEvent(
          name: 'guest_converted',
          parameters: {'method': method, 'entry': entry});

  @override
  Future<void> setFirstRunFlow(String flow) =>
      _analytics.setUserProperty(name: 'first_run_flow', value: flow);

  @override
  Future<void> trackScreenView({required String screenName}) =>
      // Without a class Firebase files every view under the Android activity
      // or iOS view controller, and all of Flutter is one of those.
      _analytics.logScreenView(screenName: screenName, screenClass: screenName);

  @override
  Future<void> trackFirstNoteCreated({required String noteType}) =>
      _analytics.logEvent(
          name: 'first_note_created', parameters: {'note_type': noteType});

  @override
  Future<void> trackGuestStarted({required String source}) =>
      _analytics.logEvent(
          name: 'guest_started', parameters: {'source': source});

  @override
  Future<void> trackCaptureOpened({required String source}) =>
      _analytics.logEvent(
          name: 'capture_opened', parameters: {'source': source});

  @override
  Future<void> trackNoteCreated({required String noteType}) =>
      _analytics.logEvent(name: 'note_created', parameters: {'note_type': noteType});

  @override
  Future<void> trackNoteUpdated({required String noteType}) =>
      _analytics.logEvent(name: 'note_updated', parameters: {'note_type': noteType});

  @override
  Future<void> trackNoteDeleted({required String noteType}) =>
      _analytics.logEvent(name: 'note_deleted', parameters: {'note_type': noteType});

  @override
  Future<void> trackNoteArchived({required String noteType}) =>
      _analytics.logEvent(name: 'note_archived', parameters: {'note_type': noteType});

  @override
  Future<void> trackNoteRestored({required String noteType}) =>
      _analytics.logEvent(name: 'note_restored', parameters: {'note_type': noteType});

  @override
  Future<void> trackNoteShared() =>
      _analytics.logEvent(name: 'note_shared');

  @override
  Future<void> trackNoteExported({required String format}) =>
      _analytics.logEvent(name: 'note_exported', parameters: {'format': format});

  @override
  Future<void> trackNotePrinted() =>
      _analytics.logEvent(name: 'note_printed');

  @override
  Future<void> trackAudioRecorded({required int durationSeconds}) =>
      _analytics.logEvent(name: 'audio_recorded', parameters: {'duration_seconds': durationSeconds});

  @override
  Future<void> trackOcrPerformed() =>
      _analytics.logEvent(name: 'ocr_performed');

  @override
  Future<void> trackDrawingSaved() =>
      _analytics.logEvent(name: 'drawing_saved');

  @override
  Future<void> trackFileAttached() =>
      _analytics.logEvent(name: 'file_attached');

  @override
  Future<void> trackFolderCreated() =>
      _analytics.logEvent(name: 'folder_created');

  @override
  Future<void> trackFolderDeleted() =>
      _analytics.logEvent(name: 'folder_deleted');

  @override
  Future<void> trackSearchPerformed({required int queryLength}) =>
      _analytics.logEvent(
          name: 'search_performed',
          parameters: {'query_length_bucket': searchLengthBucket(queryLength)});

  @override
  Future<void> trackSortChanged({required String sortBy, required String direction}) =>
      _analytics.logEvent(name: 'sort_changed', parameters: {'sort_by': sortBy, 'direction': direction});

  @override
  Future<void> trackViewModeChanged({required String viewMode}) =>
      _analytics.logEvent(name: 'view_mode_changed', parameters: {'view_mode': viewMode});

  @override
  Future<void> trackSubscriptionScreenViewed() =>
      _analytics.logEvent(name: 'subscription_screen_viewed');

  @override
  Future<void> trackCheckoutStarted({required String productId}) =>
      _analytics.logEvent(name: 'checkout_started', parameters: {'product_id': productId});

  @override
  Future<void> trackCheckoutLaunchSucceeded({required String productId}) =>
      _analytics.logEvent(
          name: 'checkout_launch_succeeded', parameters: {'product_id': productId});

  @override
  Future<void> trackCheckoutLaunchFailed({
    required String productId,
    required String reason,
  }) =>
      _analytics.logEvent(
          name: 'checkout_launch_failed',
          parameters: {'product_id': productId, 'reason': reason});

  @override
  Future<void> trackCheckoutCancelled({required String productId}) =>
      _analytics.logEvent(name: 'checkout_cancelled', parameters: {'product_id': productId});

  @override
  Future<void> trackCheckoutPending({required String productId}) =>
      _analytics.logEvent(name: 'checkout_pending', parameters: {'product_id': productId});

  @override
  Future<void> trackCheckoutError({
    required String productId,
    required String reason,
  }) =>
      _analytics.logEvent(
          name: 'checkout_error',
          parameters: {'product_id': productId, 'reason': reason});

  @override
  Future<void> trackStorePurchaseConfirmed({
    required String productId,
    required String source,
  }) =>
      _analytics.logEvent(
          name: 'store_purchase_confirmed',
          parameters: {'product_id': productId, 'source': source});

  @override
  Future<void> trackPurchaseVerified({
    required String productId,
    required String platform,
    required String source,
  }) =>
      _analytics.logEvent(
          name: 'purchase_verified',
          parameters: {
            'product_id': productId,
            'platform': platform,
            'source': source,
          });

  @override
  Future<void> trackPurchaseProvisionallyGranted({
    required String productId,
    required String platform,
    required String reason,
  }) =>
      _analytics.logEvent(
          name: 'purchase_provisionally_granted',
          parameters: {
            'product_id': productId,
            'platform': platform,
            'reason': reason,
          });

  @override
  Future<void> trackVerificationFailed({
    required String productId,
    required String reason,
  }) =>
      _analytics.logEvent(
          name: 'verification_failed',
          parameters: {'product_id': productId, 'reason': reason});

  @override
  Future<void> trackSyncStarted() =>
      _analytics.logEvent(name: 'sync_started');

  @override
  Future<void> trackSyncCompleted() =>
      _analytics.logEvent(name: 'sync_completed');

  @override
  Future<void> trackSyncFailed({required String reason}) =>
      _analytics.logEvent(name: 'sync_failed', parameters: {'reason': reason});

  @override
  Future<void> trackThemeChanged({required String theme}) =>
      _analytics.logEvent(name: 'theme_changed', parameters: {'theme': theme});

  @override
  Future<void> trackAccentColorChanged({required String colorName}) =>
      _analytics.logEvent(name: 'accent_color_changed', parameters: {'color_name': colorName});

  @override
  Future<void> trackFontChanged({required String fontFamily}) =>
      _analytics.logEvent(name: 'font_changed', parameters: {'font_family': fontFamily});

  @override
  Future<void> trackBiometricToggled({required bool enabled}) =>
      _analytics.logEvent(name: 'biometric_toggled', parameters: {'enabled': enabled});

  @override
  Future<void> trackHighContrastToggled({required bool enabled}) =>
      _analytics.logEvent(name: 'high_contrast_toggled', parameters: {'enabled': enabled});

  @override
  Future<void> trackNoteRestoredFromTrash() =>
      _analytics.logEvent(name: 'note_restored_from_trash');

  @override
  Future<void> trackTrashEmptied() =>
      _analytics.logEvent(name: 'trash_emptied');

  @override
  Future<void> trackTodoFilterChanged({required String filter}) =>
      _analytics.logEvent(name: 'todo_filter_changed', parameters: {'filter': filter});

  @override
  Future<void> trackPremiumGateShown({required String feature}) =>
      _analytics.logEvent(name: 'premium_gate_shown', parameters: {'feature': feature});

  @override
  Future<void> trackNotificationPromptShown(
          {required String attempt, required String trigger}) =>
      _analytics.logEvent(
          name: 'notification_prompt_shown',
          parameters: {'attempt': attempt, 'trigger': trigger});

  // Booleans go as 'true'/'false': Firebase parameters must be String or num.
  @override
  Future<void> trackNotificationPermissionResult(
          {required bool granted, required String outcome}) =>
      _analytics.logEvent(
          name: 'notification_permission_result',
          parameters: {'granted': '$granted', 'outcome': outcome});

  @override
  Future<void> trackReminderPermissionRequested({required bool granted}) =>
      _analytics.logEvent(
          name: 'reminder_permission_requested',
          parameters: {'granted': '$granted'});

  @override
  Future<void> trackReviewPromptRequested({required String notesBucket}) =>
      _analytics.logEvent(
          name: 'review_prompt_requested',
          parameters: {'notes_bucket': notesBucket});

  @override
  Future<void> trackNudgeScheduled({required String trigger}) => _analytics
      .logEvent(name: 'nudge_scheduled', parameters: {'trigger': trigger});

  @override
  Future<void> trackWidgetOfferShown({required String trigger}) => _analytics
      .logEvent(name: 'widget_offer_shown', parameters: {'trigger': trigger});

  @override
  Future<void> trackWidgetOfferResult({required String outcome}) =>
      _analytics.logEvent(
          name: 'widget_offer_result', parameters: {'outcome': outcome});

  @override
  Future<void> trackSecondNoteCreated(
          {required String hoursSinceFirstBucket}) =>
      _analytics.logEvent(
          name: 'second_note_created',
          parameters: {'hours_since_first_bucket': hoursSinceFirstBucket});

  @override
  Future<void> trackAppReturn({required String dayBucket}) =>
      _analytics.logEvent(
          name: 'app_return', parameters: {'day_bucket': dayBucket});

  @override
  Future<void> trackRestorePurchaseInitiated() =>
      _analytics.logEvent(name: 'restore_purchase_initiated');

  @override
  Future<void> trackFolderRenamed() =>
      _analytics.logEvent(name: 'folder_renamed');
}
