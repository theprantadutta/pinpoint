import 'dart:async';
import 'package:flutter/foundation.dart';
import 'analytics_client.dart';
import 'firebase_analytics_client.dart';
import 'logger_analytics_client.dart';

typedef _QueuedEvent = Future<void> Function(FirebaseAnalyticsClient client);

/// Multi-client analytics dispatcher.
/// Queues Firebase events until [onFirebaseReady] is called, then flushes.
/// Logger events fire immediately regardless.
class AnalyticsFacade implements AnalyticsClient {
  final LoggerAnalyticsClient? _logger;
  FirebaseAnalyticsClient? _firebaseClient;
  bool _firebaseReady = false;
  final List<_QueuedEvent> _eventQueue = [];

  AnalyticsFacade({LoggerAnalyticsClient? logger}) : _logger = logger;

  /// Call after Firebase.initializeApp() completes.
  /// Firebase analytics only activates in release mode.
  void onFirebaseReady() {
    if (kDebugMode) {
      // Discard any queued events — no Firebase analytics in debug mode
      _eventQueue.clear();
      return;
    }
    _firebaseClient = FirebaseAnalyticsClient();
    _firebaseReady = true;
    _flushQueue();
  }

  void _flushQueue() {
    if (!_firebaseReady || _firebaseClient == null) return;
    final queued = List<_QueuedEvent>.from(_eventQueue);
    _eventQueue.clear();
    for (final event in queued) {
      unawaited(event(_firebaseClient!));
    }
  }

  void _trackFirebase(_QueuedEvent event) {
    if (_firebaseReady && _firebaseClient != null) {
      unawaited(event(_firebaseClient!));
    } else {
      _eventQueue.add(event);
    }
  }

  // Auth
  @override
  Future<void> trackSignUp({required String method}) async {
    unawaited(_logger?.trackSignUp(method: method));
    _trackFirebase((c) => c.trackSignUp(method: method));
  }

  @override
  Future<void> trackLogin({required String method}) async {
    unawaited(_logger?.trackLogin(method: method));
    _trackFirebase((c) => c.trackLogin(method: method));
  }

  @override
  Future<void> trackLogout() async {
    unawaited(_logger?.trackLogout());
    _trackFirebase((c) => c.trackLogout());
  }

  @override
  Future<void> trackAccountLink({required String method}) async {
    unawaited(_logger?.trackAccountLink(method: method));
    _trackFirebase((c) => c.trackAccountLink(method: method));
  }

  @override
  Future<void> setUserId(String? userId) async {
    unawaited(_logger?.setUserId(userId));
    _trackFirebase((c) => c.setUserId(userId));
  }

  // Onboarding
  @override
  Future<void> trackOnboardingComplete() async {
    unawaited(_logger?.trackOnboardingComplete());
    _trackFirebase((c) => c.trackOnboardingComplete());
  }

  @override
  Future<void> trackTermsAccepted({required String method}) async {
    unawaited(_logger?.trackTermsAccepted(method: method));
    _trackFirebase((c) => c.trackTermsAccepted(method: method));
  }

  @override
  Future<void> trackOnboardingChoice({required String choice}) async {
    unawaited(_logger?.trackOnboardingChoice(choice: choice));
    _trackFirebase((c) => c.trackOnboardingChoice(choice: choice));
  }

  @override
  Future<void> trackGuestConverted({
    required String method,
    required String entry,
  }) async {
    unawaited(_logger?.trackGuestConverted(method: method, entry: entry));
    _trackFirebase(
        (c) => c.trackGuestConverted(method: method, entry: entry));
  }

  @override
  Future<void> setFirstRunFlow(String flow) async {
    unawaited(_logger?.setFirstRunFlow(flow));
    _trackFirebase((c) => c.setFirstRunFlow(flow));
  }

  // Screen views
  @override
  Future<void> trackScreenView({required String screenName}) async {
    unawaited(_logger?.trackScreenView(screenName: screenName));
    _trackFirebase((c) => c.trackScreenView(screenName: screenName));
  }

  // Notes
  @override
  Future<void> trackNoteCreated({required String noteType}) async {
    unawaited(_logger?.trackNoteCreated(noteType: noteType));
    _trackFirebase((c) => c.trackNoteCreated(noteType: noteType));
  }

  @override
  Future<void> trackFirstNoteCreated({required String noteType}) async {
    unawaited(_logger?.trackFirstNoteCreated(noteType: noteType));
    _trackFirebase((c) => c.trackFirstNoteCreated(noteType: noteType));
  }

  @override
  Future<void> trackGuestStarted({required String source}) async {
    unawaited(_logger?.trackGuestStarted(source: source));
    _trackFirebase((c) => c.trackGuestStarted(source: source));
  }

  @override
  Future<void> trackCaptureOpened({required String source}) async {
    unawaited(_logger?.trackCaptureOpened(source: source));
    _trackFirebase((c) => c.trackCaptureOpened(source: source));
  }

  @override
  Future<void> trackNoteUpdated({required String noteType}) async {
    unawaited(_logger?.trackNoteUpdated(noteType: noteType));
    _trackFirebase((c) => c.trackNoteUpdated(noteType: noteType));
  }

  @override
  Future<void> trackNoteDeleted({required String noteType}) async {
    unawaited(_logger?.trackNoteDeleted(noteType: noteType));
    _trackFirebase((c) => c.trackNoteDeleted(noteType: noteType));
  }

  @override
  Future<void> trackNoteArchived({required String noteType}) async {
    unawaited(_logger?.trackNoteArchived(noteType: noteType));
    _trackFirebase((c) => c.trackNoteArchived(noteType: noteType));
  }

  @override
  Future<void> trackNoteRestored({required String noteType}) async {
    unawaited(_logger?.trackNoteRestored(noteType: noteType));
    _trackFirebase((c) => c.trackNoteRestored(noteType: noteType));
  }

  @override
  Future<void> trackNoteShared() async {
    unawaited(_logger?.trackNoteShared());
    _trackFirebase((c) => c.trackNoteShared());
  }

  @override
  Future<void> trackNoteExported({required String format}) async {
    unawaited(_logger?.trackNoteExported(format: format));
    _trackFirebase((c) => c.trackNoteExported(format: format));
  }

  @override
  Future<void> trackNotePrinted() async {
    unawaited(_logger?.trackNotePrinted());
    _trackFirebase((c) => c.trackNotePrinted());
  }

  // Media
  @override
  Future<void> trackAudioRecorded({required int durationSeconds}) async {
    unawaited(_logger?.trackAudioRecorded(durationSeconds: durationSeconds));
    _trackFirebase((c) => c.trackAudioRecorded(durationSeconds: durationSeconds));
  }

  @override
  Future<void> trackOcrPerformed() async {
    unawaited(_logger?.trackOcrPerformed());
    _trackFirebase((c) => c.trackOcrPerformed());
  }

  @override
  Future<void> trackDrawingSaved() async {
    unawaited(_logger?.trackDrawingSaved());
    _trackFirebase((c) => c.trackDrawingSaved());
  }

  @override
  Future<void> trackFileAttached() async {
    unawaited(_logger?.trackFileAttached());
    _trackFirebase((c) => c.trackFileAttached());
  }

  // Folders
  @override
  Future<void> trackFolderCreated() async {
    unawaited(_logger?.trackFolderCreated());
    _trackFirebase((c) => c.trackFolderCreated());
  }

  @override
  Future<void> trackFolderDeleted() async {
    unawaited(_logger?.trackFolderDeleted());
    _trackFirebase((c) => c.trackFolderDeleted());
  }

  // Search & Organization
  @override
  Future<void> trackSearchPerformed({required int queryLength}) async {
    unawaited(_logger?.trackSearchPerformed(queryLength: queryLength));
    _trackFirebase((c) => c.trackSearchPerformed(queryLength: queryLength));
  }

  @override
  Future<void> trackSortChanged({required String sortBy, required String direction}) async {
    unawaited(_logger?.trackSortChanged(sortBy: sortBy, direction: direction));
    _trackFirebase((c) => c.trackSortChanged(sortBy: sortBy, direction: direction));
  }

  @override
  Future<void> trackViewModeChanged({required String viewMode}) async {
    unawaited(_logger?.trackViewModeChanged(viewMode: viewMode));
    _trackFirebase((c) => c.trackViewModeChanged(viewMode: viewMode));
  }

  // Subscription
  @override
  Future<void> trackSubscriptionScreenViewed() async {
    unawaited(_logger?.trackSubscriptionScreenViewed());
    _trackFirebase((c) => c.trackSubscriptionScreenViewed());
  }

  @override
  Future<void> trackCheckoutStarted({required String productId}) async {
    unawaited(_logger?.trackCheckoutStarted(productId: productId));
    _trackFirebase((c) => c.trackCheckoutStarted(productId: productId));
  }

  @override
  Future<void> trackCheckoutLaunchSucceeded({required String productId}) async {
    unawaited(_logger?.trackCheckoutLaunchSucceeded(productId: productId));
    _trackFirebase((c) => c.trackCheckoutLaunchSucceeded(productId: productId));
  }

  @override
  Future<void> trackCheckoutLaunchFailed({
    required String productId,
    required String reason,
  }) async {
    unawaited(_logger?.trackCheckoutLaunchFailed(productId: productId, reason: reason));
    _trackFirebase((c) => c.trackCheckoutLaunchFailed(productId: productId, reason: reason));
  }

  @override
  Future<void> trackCheckoutCancelled({required String productId}) async {
    unawaited(_logger?.trackCheckoutCancelled(productId: productId));
    _trackFirebase((c) => c.trackCheckoutCancelled(productId: productId));
  }

  @override
  Future<void> trackCheckoutPending({required String productId}) async {
    unawaited(_logger?.trackCheckoutPending(productId: productId));
    _trackFirebase((c) => c.trackCheckoutPending(productId: productId));
  }

  @override
  Future<void> trackCheckoutError({
    required String productId,
    required String reason,
  }) async {
    unawaited(_logger?.trackCheckoutError(productId: productId, reason: reason));
    _trackFirebase((c) => c.trackCheckoutError(productId: productId, reason: reason));
  }

  @override
  Future<void> trackStorePurchaseConfirmed({
    required String productId,
    required String source,
  }) async {
    unawaited(_logger?.trackStorePurchaseConfirmed(productId: productId, source: source));
    _trackFirebase((c) => c.trackStorePurchaseConfirmed(productId: productId, source: source));
  }

  @override
  Future<void> trackPurchaseVerified({
    required String productId,
    required String platform,
    required String source,
  }) async {
    unawaited(_logger?.trackPurchaseVerified(
        productId: productId, platform: platform, source: source));
    _trackFirebase((c) => c.trackPurchaseVerified(
        productId: productId, platform: platform, source: source));
  }

  @override
  Future<void> trackPurchaseProvisionallyGranted({
    required String productId,
    required String platform,
    required String reason,
  }) async {
    unawaited(_logger?.trackPurchaseProvisionallyGranted(
        productId: productId, platform: platform, reason: reason));
    _trackFirebase((c) => c.trackPurchaseProvisionallyGranted(
        productId: productId, platform: platform, reason: reason));
  }

  @override
  Future<void> trackVerificationFailed({
    required String productId,
    required String reason,
  }) async {
    unawaited(_logger?.trackVerificationFailed(productId: productId, reason: reason));
    _trackFirebase((c) => c.trackVerificationFailed(productId: productId, reason: reason));
  }

  // Sync
  @override
  Future<void> trackSyncStarted() async {
    unawaited(_logger?.trackSyncStarted());
    _trackFirebase((c) => c.trackSyncStarted());
  }

  @override
  Future<void> trackSyncCompleted() async {
    unawaited(_logger?.trackSyncCompleted());
    _trackFirebase((c) => c.trackSyncCompleted());
  }

  @override
  Future<void> trackSyncFailed({required String reason}) async {
    unawaited(_logger?.trackSyncFailed(reason: reason));
    _trackFirebase((c) => c.trackSyncFailed(reason: reason));
  }

  // Settings
  @override
  Future<void> trackThemeChanged({required String theme}) async {
    unawaited(_logger?.trackThemeChanged(theme: theme));
    _trackFirebase((c) => c.trackThemeChanged(theme: theme));
  }

  @override
  Future<void> trackAccentColorChanged({required String colorName}) async {
    unawaited(_logger?.trackAccentColorChanged(colorName: colorName));
    _trackFirebase((c) => c.trackAccentColorChanged(colorName: colorName));
  }

  @override
  Future<void> trackFontChanged({required String fontFamily}) async {
    unawaited(_logger?.trackFontChanged(fontFamily: fontFamily));
    _trackFirebase((c) => c.trackFontChanged(fontFamily: fontFamily));
  }

  @override
  Future<void> trackBiometricToggled({required bool enabled}) async {
    unawaited(_logger?.trackBiometricToggled(enabled: enabled));
    _trackFirebase((c) => c.trackBiometricToggled(enabled: enabled));
  }

  @override
  Future<void> trackHighContrastToggled({required bool enabled}) async {
    unawaited(_logger?.trackHighContrastToggled(enabled: enabled));
    _trackFirebase((c) => c.trackHighContrastToggled(enabled: enabled));
  }

  // Trash
  @override
  Future<void> trackNoteRestoredFromTrash() async {
    unawaited(_logger?.trackNoteRestoredFromTrash());
    _trackFirebase((c) => c.trackNoteRestoredFromTrash());
  }

  @override
  Future<void> trackTrashEmptied() async {
    unawaited(_logger?.trackTrashEmptied());
    _trackFirebase((c) => c.trackTrashEmptied());
  }

  // Todo
  @override
  Future<void> trackTodoFilterChanged({required String filter}) async {
    unawaited(_logger?.trackTodoFilterChanged(filter: filter));
    _trackFirebase((c) => c.trackTodoFilterChanged(filter: filter));
  }

  // Premium
  @override
  Future<void> trackPremiumGateShown({required String feature}) async {
    unawaited(_logger?.trackPremiumGateShown(feature: feature));
    _trackFirebase((c) => c.trackPremiumGateShown(feature: feature));
  }

  // Notifications and rating
  @override
  Future<void> trackNotificationPromptShown(
      {required String attempt, required String trigger}) async {
    unawaited(_logger?.trackNotificationPromptShown(
        attempt: attempt, trigger: trigger));
    _trackFirebase((c) =>
        c.trackNotificationPromptShown(attempt: attempt, trigger: trigger));
  }

  @override
  Future<void> trackNotificationPermissionResult(
      {required bool granted, required String outcome}) async {
    unawaited(_logger?.trackNotificationPermissionResult(
        granted: granted, outcome: outcome));
    _trackFirebase((c) =>
        c.trackNotificationPermissionResult(granted: granted, outcome: outcome));
  }

  @override
  Future<void> trackReminderPermissionRequested({required bool granted}) async {
    unawaited(_logger?.trackReminderPermissionRequested(granted: granted));
    _trackFirebase((c) => c.trackReminderPermissionRequested(granted: granted));
  }

  @override
  Future<void> trackReviewPromptRequested({required String notesBucket}) async {
    unawaited(_logger?.trackReviewPromptRequested(notesBucket: notesBucket));
    _trackFirebase(
        (c) => c.trackReviewPromptRequested(notesBucket: notesBucket));
  }

  @override
  Future<void> trackNudgeScheduled({required String trigger}) async {
    unawaited(_logger?.trackNudgeScheduled(trigger: trigger));
    _trackFirebase((c) => c.trackNudgeScheduled(trigger: trigger));
  }

  // Early retention
  @override
  Future<void> trackWidgetOfferShown({required String trigger}) async {
    unawaited(_logger?.trackWidgetOfferShown(trigger: trigger));
    _trackFirebase((c) => c.trackWidgetOfferShown(trigger: trigger));
  }

  @override
  Future<void> trackWidgetOfferResult({required String outcome}) async {
    unawaited(_logger?.trackWidgetOfferResult(outcome: outcome));
    _trackFirebase((c) => c.trackWidgetOfferResult(outcome: outcome));
  }

  @override
  Future<void> trackSecondNoteCreated(
      {required String hoursSinceFirstBucket}) async {
    unawaited(_logger?.trackSecondNoteCreated(
        hoursSinceFirstBucket: hoursSinceFirstBucket));
    _trackFirebase((c) => c.trackSecondNoteCreated(
        hoursSinceFirstBucket: hoursSinceFirstBucket));
  }

  @override
  Future<void> trackAppReturn({required String dayBucket}) async {
    unawaited(_logger?.trackAppReturn(dayBucket: dayBucket));
    _trackFirebase((c) => c.trackAppReturn(dayBucket: dayBucket));
  }

  // Subscription
  @override
  Future<void> trackRestorePurchaseInitiated() async {
    unawaited(_logger?.trackRestorePurchaseInitiated());
    _trackFirebase((c) => c.trackRestorePurchaseInitiated());
  }

  // Folders
  @override
  Future<void> trackFolderRenamed() async {
    unawaited(_logger?.trackFolderRenamed());
    _trackFirebase((c) => c.trackFolderRenamed());
  }
}
