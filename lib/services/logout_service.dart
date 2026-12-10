import 'package:pinpoint/services/backup/google_drive_authorization.dart';
import 'package:pinpoint/services/encryption_service.dart';
import 'package:pinpoint/services/pending_usage.dart';
import 'package:pinpoint/services/subscription_manager.dart';
import 'package:pinpoint/constants/shared_preference_keys.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database/database.dart';
import '../sync/sync_manager.dart';
import '../service_locators/init_service_locators.dart';
import '../services/analytics/analytics_facade.dart';
import '../services/backend_auth_service.dart';
import '../services/google_sign_in_service.dart';
import 'note_attachments/note_attachment_service.dart';
import '../sync/held_back_notes.dart';

/// Result of logout validation
class LogoutValidationResult {
  final bool canProceed;
  final String? errorMessage;
  final LogoutBlockReason? blockReason;
  final int? audioNotesCount;

  LogoutValidationResult({
    required this.canProceed,
    this.errorMessage,
    this.blockReason,
    this.audioNotesCount,
  });
}

/// Reasons why logout might be blocked
enum LogoutBlockReason {
  audioNotesExist,
  syncFailed,
}

/// Logout service phases for progress tracking
enum LogoutPhase {
  validating,
  syncing,
  cleaningData,
  signingOut,
  completed,
}

/// Service to handle complete logout flow with validation and cleanup
class LogoutService {
  final AppDatabase _database;
  final SyncManager _syncManager;
  final BackendAuthService _backendAuthService;
  final GoogleSignInService _googleSignInService;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  // Progress tracking
  LogoutPhase _currentPhase = LogoutPhase.validating;
  Function(LogoutPhase)? onPhaseChanged;

  LogoutService({
    required AppDatabase database,
    required SyncManager syncManager,
    required BackendAuthService backendAuthService,
    required GoogleSignInService googleSignInService,
  })  : _database = database,
        _syncManager = syncManager,
        _backendAuthService = backendAuthService,
        _googleSignInService = googleSignInService;

  /// Factory constructor using service locator
  factory LogoutService.fromServiceLocator({
    required BackendAuthService backendAuthService,
    required GoogleSignInService googleSignInService,
  }) {
    return LogoutService(
      database: getIt<AppDatabase>(),
      syncManager: getIt<SyncManager>(),
      backendAuthService: backendAuthService,
      googleSignInService: googleSignInService,
    );
  }

  LogoutPhase get currentPhase => _currentPhase;

  /// Main logout method - validates, syncs, and cleans up
  /// With [skipSync] (the user chose "Force sign out" after the sync failed)
  /// unsynced notes are given up, but the account is still signed out and
  /// this device still cleared.
  Future<bool> performLogout({bool skipSync = false}) async {
    try {
      // Track analytics
      final analytics = getIt<AnalyticsFacade>();
      analytics.trackLogout();
      analytics.setUserId(null);

      // Phase 1: Validation
      _updatePhase(LogoutPhase.validating);
      final validation = await validateLogout();

      if (!validation.canProceed) {
        debugPrint(
            '❌ [LogoutService] Logout validation failed: ${validation.errorMessage}');
        return false;
      }

      // Phase 2: Sync unsynced notes
      _updatePhase(LogoutPhase.syncing);
      final syncSuccess = skipSync || await _syncUnsyncedNotes();

      if (!syncSuccess) {
        debugPrint('❌ [LogoutService] Sync failed - cannot proceed with logout');
        // Throw error to show user the "Force Logout" dialog
        throw Exception('Sync failed - unsynced notes will be lost if you continue');
      }

      // Phase 3: Sign out from backend (BEFORE clearing auth token)
      _updatePhase(LogoutPhase.signingOut);
      await _signOutFromBackend();

      // Phase 4: Clean up local data (AFTER backend logout)
      _updatePhase(LogoutPhase.cleaningData);
      await _cleanupLocalData();

      // Phase 5: Complete
      _updatePhase(LogoutPhase.completed);
      debugPrint('✅ [LogoutService] Logout completed successfully');

      return true;
    } catch (e, stackTrace) {
      debugPrint('❌ [LogoutService] Logout failed: $e');
      debugPrint('Stack trace: $stackTrace');
      rethrow;
    }
  }

  /// Permanently delete the account: backend deletion + full local wipe.
  ///
  /// Unlike [performLogout], this intentionally does NOT sync pending changes or
  /// block on local audio notes — all data is being destroyed by design
  /// (App Store Guideline 5.1.1(v) / Google Play in-app account deletion).
  ///
  /// Order matters: the backend delete happens first (it needs a valid auth
  /// token); only then do we tear down local data and sign out of providers.
  Future<bool> performAccountDeletion() async {
    try {
      final analytics = getIt<AnalyticsFacade>();
      analytics.trackLogout();
      analytics.setUserId(null);

      // 1. Delete the account on the backend (requires a valid token). This is
      //    the authoritative step and the only one allowed to fail the request.
      _updatePhase(LogoutPhase.signingOut);
      await _backendAuthService.deleteAccountOnServer();

      // 2. Sign out of Google/Firebase (Firebase sign-out also covers Apple).
      try {
        await _googleSignInService.signOut();
      } catch (e) {
        debugPrint('⚠️ [LogoutService] Provider sign-out during deletion: $e');
      }

      // 3. Wipe all local data. Best-effort from here on: the account is
      //    already gone server-side, so a failure to scrub the device must not
      //    report "deletion failed" and strand the user on a signed-in screen
      //    for an account that no longer exists.
      _updatePhase(LogoutPhase.cleaningData);
      try {
        await _cleanupLocalData();
      } catch (e, stackTrace) {
        debugPrint('⚠️ [LogoutService] Local wipe after deletion failed: $e');
        debugPrint('Stack trace: $stackTrace');
      }

      // 4. Only now flip auth state. Doing this earlier rebuilt the Settings
      //    account section and disposed the widget running this flow.
      await _backendAuthService.resetLocalAuthState();

      _updatePhase(LogoutPhase.completed);
      debugPrint('✅ [LogoutService] Account deletion completed successfully');
      return true;
    } catch (e, stackTrace) {
      debugPrint('❌ [LogoutService] Account deletion failed: $e');
      debugPrint('Stack trace: $stackTrace');
      rethrow;
    }
  }

  /// Validate if logout can proceed
  Future<LogoutValidationResult> validateLogout() async {
    try {
      // Check for audio notes (BLOCKER)
      final audioNotesCount = await _getAudioNotesCount();

      if (audioNotesCount > 0) {
        return LogoutValidationResult(
          canProceed: false,
          // Diagnostic only — never shown. [blockReason] and [audioNotesCount]
          // carry everything the UI needs, and settings_screen renders the
          // localized, correctly-pluralized sentence from those instead. A
          // service has no BuildContext and so cannot localize; composing a
          // user-facing sentence here would hardcode English.
          errorMessage:
              'Blocked: $audioNotesCount local-only audio note(s) would be lost',
          blockReason: LogoutBlockReason.audioNotesExist,
          audioNotesCount: audioNotesCount,
        );
      }

      // All validation passed
      return LogoutValidationResult(canProceed: true);
    } catch (e) {
      debugPrint('❌ [LogoutService] Validation error: $e');
      return LogoutValidationResult(
        canProceed: false,
        errorMessage: 'Validation failed: $e',
      );
    }
  }

  /// Check if there are unsynced notes
  Future<bool> hasUnsyncedNotes() async {
    try {
      final unsyncedNotes = await (_database.select(_database.notes)
            ..where((tbl) => tbl.isSynced.equals(false)))
          .get();

      return unsyncedNotes.isNotEmpty;
    } catch (e) {
      debugPrint('❌ [LogoutService] Error checking unsynced notes: $e');
      return false;
    }
  }

  /// Get count of unsynced notes
  Future<int> getUnsyncedNotesCount() async {
    try {
      final unsyncedNotes = await (_database.select(_database.notes)
            ..where((tbl) => tbl.isSynced.equals(false)))
          .get();

      return unsyncedNotes.length;
    } catch (e) {
      debugPrint('❌ [LogoutService] Error counting unsynced notes: $e');
      return 0;
    }
  }

  /// Sync unsynced notes before logout
  Future<bool> _syncUnsyncedNotes() async {
    try {
      // Check if there are unsynced notes
      final hasUnsynced = await hasUnsyncedNotes();

      if (!hasUnsynced) {
        debugPrint('✅ [LogoutService] No unsynced notes, skipping sync');
        return true;
      }

      final unsyncedCount = await getUnsyncedNotesCount();
      debugPrint('📤 [LogoutService] Syncing $unsyncedCount unsynced notes...');

      // Perform sync (upload only)
      final result = await _syncManager.upload();

      if (result.success) {
        debugPrint('✅ [LogoutService] Sync completed: ${result.message}');
        return true;
      } else {
        debugPrint('❌ [LogoutService] Sync failed: ${result.message}');
        return false;
      }
    } catch (e) {
      debugPrint('❌ [LogoutService] Sync error: $e');
      return false;
    }
  }

  /// Clean up all local data
  Future<void> _cleanupLocalData() async {
    try {
      // 1. Delete audio files from filesystem
      await _deleteAudioFiles();

      HeldBackNotes.reset();

      // 1b. Attached images and files (the table goes with wipeAllData).
      try {
        final dir = await NoteAttachmentService.directory();
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (e) {
        debugPrint('⚠️ [LogoutService] Attachment files not deleted: $e');
      }

      // 2. Clear database tables
      await _clearDatabase();

      // 3. Clear secure storage (auth token & encryption key)
      await _clearSecureStorage();

      // 4. Clear SharedPreferences (selective - keep UI prefs)
      await _clearSharedPreferences();

      // 5. Drop Google Drive backup access, so the next account to sign in
      // here does not inherit this one's Drive. Its backups stay in Drive.
      try {
        await const GoogleDriveAuthorization().revoke().timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint('ℹ️ [LogoutService] Drive access not revoked: $e');
      }

      debugPrint('✅ [LogoutService] Local data cleanup completed');
    } catch (e) {
      debugPrint('❌ [LogoutService] Cleanup error: $e');
      rethrow;
    }
  }

  /// Delete all recorded audio files from the filesystem.
  ///
  /// Both note families have to be swept. The legacy `audio_notes` table is
  /// where recordings used to live; every recording made by the shipping
  /// editor goes to `voice_notes_v2`, so looking only at the old table left
  /// every voice recording on disk after a sign-out or an account deletion.
  ///
  /// A [VoiceNotesV2] row keeps its local path even once uploaded; one synced
  /// down before its audio arrived may hold a server path, which simply does
  /// not exist on disk and is skipped.
  Future<void> _deleteAudioFiles() async {
    try {
      final paths = <String>{
        for (final note in await _database.select(_database.audioNotes).get())
          note.audioFilePath,
        for (final note in await _database.select(_database.voiceNotesV2).get())
          note.audioFilePath,
      }..removeWhere((path) => path.isEmpty);

      if (paths.isEmpty) {
        debugPrint('ℹ️ [LogoutService] No audio files to delete');
        return;
      }

      debugPrint('🗑️ [LogoutService] Deleting ${paths.length} audio files...');

      int deletedCount = 0;
      for (final path in paths) {
        try {
          final file = File(path);
          if (await file.exists()) {
            await file.delete();
            deletedCount++;
          }
        } catch (e) {
          debugPrint(
              '⚠️ [LogoutService] Failed to delete audio file: $path - $e');
          // Continue with other files
        }
      }

      debugPrint('✅ [LogoutService] Deleted $deletedCount audio files');
    } catch (e) {
      debugPrint('❌ [LogoutService] Error deleting audio files: $e');
      // Don't fail logout if audio deletion fails
    }
  }

  /// Clear every table in the local database.
  ///
  /// This used to delete only `notes` and `note_folders` and trust "CASCADE
  /// will handle related tables". Nothing enforced those cascades, so note
  /// bodies, checklist items, attachments and the whole V2 note family
  /// survived a wipe that claimed to have destroyed them. The wipe now lives
  /// on the database itself — see [AppDatabase.wipeAllData].
  Future<void> _clearDatabase() async {
    try {
      debugPrint('🗑️ [LogoutService] Clearing database...');
      final clearedRows = await _database.wipeAllData();
      debugPrint(
          '✅ [LogoutService] Database cleared: $clearedRows rows across '
          '${_database.allTables.length} tables');
    } catch (e) {
      debugPrint('❌ [LogoutService] Error clearing database: $e');
      rethrow;
    }
  }

  /// Clear secure storage (auth tokens & encryption key)
  Future<void> _clearSecureStorage() async {
    try {
      debugPrint('🗑️ [LogoutService] Clearing secure storage...');

      await _secureStorage.delete(key: 'auth_token');
      await _secureStorage.delete(key: 'refresh_token');
      await _secureStorage.delete(key: 'encryption_key');
      // And from memory, or the next account to sign in this session would
      // read its notes with this one's key.
      SecureEncryptionService.forgetKey();

      debugPrint('✅ [LogoutService] Secure storage cleared');
    } catch (e) {
      debugPrint('❌ [LogoutService] Error clearing secure storage: $e');
      rethrow;
    }
  }

  /// Clear SharedPreferences (selective - preserve UI preferences)
  Future<void> _clearSharedPreferences() async {
    try {
      debugPrint('🗑️ [LogoutService] Clearing SharedPreferences...');

      final prefs = await SharedPreferences.getInstance();

      // Keys that describe this install or the person holding it, not the
      // account. Everything else goes: tokens, profile, sync state, usage
      // counters. Keep in step with the keys the app writes — when this list
      // was stale, signing out reset onboarding, terms, theme and language,
      // and dropped the device id, which detached a purchase made on this
      // phone from its subscription record.
      final keysToKeep = <String>{
        // Appearance and language
        kIsDarkModeKey, kThemeModeKey, kAccentColorKey, kHighContrastKey,
        kFlexSchemeKey, kSelectedFontKey, kDoodlesEnabledKey,
        kAppearanceUpdatedAtKey, kLocaleKey, kHighRefreshRateKey,
        kBiometricKey,
        kHomeScreenViewTypeKey, kHomeScreenSortTypeKey, kHomeScreenSortDirectionKey,
        // First-run state
        kHasCompletedOnboardingKey, kOnboardingVersionKey, kHasCompletedWalkthroughKey,
        kHasAcceptedTermsKey, kTermsAcceptedDateKey,
        // (Not the "default folders created" flags: they describe the
        // database cleared below. Kept, they stopped the default folders being
        // recreated for the next account, and every note save then failed.)
        'notification_permission_requested',
        // The rest of this device's prompt history, so signing out does not
        // reset the review cooldown.
        'review_first_use_ms', 'review_last_prompt_ms',
        // The come-back reminder switch in Settings (ComeBackNudge.enabledKey).
        'come_back_nudge_enabled',
        // Early-retention funnel history (AppReturnEvent.reportedKey,
        // FirstNoteEvent.firstNoteAtKey).
        'app_return_reported_buckets',
        'first_note_created_at_ms',
        // This install's identity and its store purchases. A purchase made
        // on this phone belongs to the phone's store account, not to the
        // Pinpoint account that just signed out.
        'device_id', SubscriptionManager.legacyDeviceIdKey,
        SubscriptionManager.reverifyOwnedPurchasesKey,
        'iap_delivered_purchase_ids', 'subscription_pending_verification',
        // Update prompts this device has snoozed
        'in_app_update_declined_ms', 'app_release_declined_ms',
        // Offline usage not yet reported. Tagged with its account, so it is
        // replayed only if that account signs back in this month.
        PendingUsage.prefsKey,
      };

      // Get all keys
      final allKeys = prefs.getKeys();

      // Remove keys that should not be preserved
      for (final key in allKeys) {
        if (!keysToKeep.contains(key)) {
          await prefs.remove(key);
        }
      }

      debugPrint(
          '✅ [LogoutService] SharedPreferences cleared (preserved ${keysToKeep.length} UI preferences)');
    } catch (e) {
      debugPrint('❌ [LogoutService] Error clearing SharedPreferences: $e');
      // Don't fail logout if SharedPreferences clearing fails
    }
  }

  /// Sign out from backend (must be called BEFORE clearing auth token)
  Future<void> _signOutFromBackend() async {
    try {
      debugPrint('👋 [LogoutService] Signing out from backend...');

      // Logout from backend (clears state & token on backend)
      // This must be called BEFORE we delete the auth token locally
      await _backendAuthService.logout();

      // Sign out from Google (doesn't require backend auth)
      await _googleSignInService.signOut();

      debugPrint('✅ [LogoutService] Signed out from backend and Google');
    } catch (e) {
      debugPrint('❌ [LogoutService] Error signing out from backend: $e');
      // Continue even if backend sign out fails
      // We'll still clear local data

      // Try to sign out from Google anyway
      try {
        await _googleSignInService.signOut();
      } catch (googleError) {
        debugPrint('❌ [LogoutService] Error signing out from Google: $googleError');
      }
    }
  }

  /// Get count of audio notes
  Future<int> _getAudioNotesCount() async {
    try {
      final audioNotes = await _database.select(_database.audioNotes).get();
      return audioNotes.length;
    } catch (e) {
      debugPrint('❌ [LogoutService] Error counting audio notes: $e');
      return 0;
    }
  }

  /// Update current phase and notify
  void _updatePhase(LogoutPhase phase) {
    _currentPhase = phase;
    onPhaseChanged?.call(phase);
  }
}
