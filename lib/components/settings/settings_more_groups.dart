import '../../screens/backup_screen.dart';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:pinpoint/generated/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../design_system/design_system.dart';
import '../../navigation/app_navigation.dart';
import '../../screens/archive_screen.dart';
import '../../screens/display_screen.dart';
import '../../screens/language_screen.dart';
import '../../screens/sync_debug_screen.dart';
import '../../screens/sync_screen.dart';
import '../../screens/terms_acceptance_screen.dart';
import '../../screens/trash_screen.dart';
import '../../service_locators/init_service_locators.dart';
import '../../services/analytics/analytics_facade.dart';
import '../../services/app_review_service.dart';
import '../../services/backend_auth_service.dart';
import '../../services/capture/home_widget_pinner.dart';
import '../../services/come_back_nudge.dart';
import '../../services/drift_note_service.dart';
import '../../services/firebase_notification_service.dart';
import '../../services/locale_controller.dart';
import '../../services/walkthrough_service.dart';
import '../../util/show_a_toast.dart';
import '../shared/notification_prompt.dart';
import '../shared/widget_offer.dart';
import 'settings_about_sheet.dart';
import 'settings_widgets.dart';

/// GENERAL: language, display, notifications, the come-back reminder and
/// (Android) the home screen widget.
///
/// Notifications and the widget are offered here and nowhere else: since
/// Dec 2026 nothing asks for them after a note is saved.
class SettingsGeneralGroup extends StatefulWidget {
  const SettingsGeneralGroup({super.key});

  /// The quick-capture widget exists on Android only.
  @visibleForTesting
  static bool showWidgetRow = Platform.isAndroid;

  @override
  State<SettingsGeneralGroup> createState() => _SettingsGeneralGroupState();
}

class _SettingsGeneralGroupState extends State<SettingsGeneralGroup>
    with WidgetsBindingObserver {
  bool? _notificationsOn;
  bool _nudgeOn = false;

  /// The system was asked on this visit and said no. Asking again would
  /// show nothing on some phones, so the next tap opens its settings page.
  bool _askedThisVisit = false;

  /// The launcher's pin dialog is up; a second tap would stack another.
  bool _pinning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _readNotifications();
    ComeBackNudge.isEnabled().then((on) {
      if (mounted) setState(() => _nudgeOn = on);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the system settings page is the moment the answer can
  // change.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _readNotifications();
  }

  Future<void> _readNotifications() async {
    bool on;
    try {
      on = await Permission.notification.isGranted;
    } catch (_) {
      on = false;
    }
    if (mounted) setState(() => _notificationsOn = on);
  }

  /// Off: ask the system (or open its settings page where it will not ask).
  /// On: the system settings page, the only place to turn them off.
  Future<void> _onNotificationsTap() async {
    PinpointHaptics.medium();
    if (_notificationsOn == true) {
      await openAppSettings();
      return;
    }
    await _turnOnNotifications(trigger: 'settings');
  }

  Future<bool> _turnOnNotifications({required String trigger}) async {
    final granted = await NotificationPrompt.enableFromSettings(
      trigger: trigger,
      useSystemSettings: _askedThisVisit,
    );
    if (!granted) _askedThisVisit = true;
    await _readNotifications();
    return granted;
  }

  Future<void> _setNudge(bool on) async {
    PinpointHaptics.light();
    final l10n = AppL10n.of(context);
    if (on && _notificationsOn != true) {
      final granted = await _turnOnNotifications(trigger: 'settings_nudge');
      if (!mounted) return;
      if (!granted) {
        showInfoToast(
          context: context,
          title: l10n.stNudgeNeedsNotificationsTitle,
          description: l10n.stNudgeNeedsNotificationsBody,
        );
        return;
      }
    }
    setState(() => _nudgeOn = on);
    await ComeBackNudge.setEnabled(on,
        title: l10n.nudgeTitle, body: l10n.nudgeBody);
    if (on) getIt<AnalyticsFacade>().trackNudgeScheduled(trigger: 'settings');
  }

  Future<void> _addWidget() async {
    if (_pinning) return;
    PinpointHaptics.medium();
    final l10n = AppL10n.of(context);
    _pinning = true;
    try {
      final outcome = await WidgetOffer.addFromSettings();
      if (outcome == PinOutcome.unsupported && mounted) {
        showInfoToast(
          context: context,
          title: l10n.stHomeWidgetManualTitle,
          description: l10n.stHomeWidgetManualBody,
        );
      }
    } finally {
      _pinning = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final locale = context.watch<LocaleController>().locale;

    return SketchGroup(
      children: [
        SketchRow(
          label: l10n.settingsLanguageTitle,
          value: locale == null
              ? l10n.languageSystemDefault
              : LocaleController.displayName(locale),
          onTap: () {
            PinpointHaptics.medium();
            AppNavigation.router.push(LanguageScreen.kRouteName);
          },
        ),
        SketchRow(
          label: l10n.setDisplay,
          subtitle: l10n.setDisplaySubtitle,
          onTap: () {
            PinpointHaptics.medium();
            AppNavigation.router.push(DisplayScreen.kRouteName);
          },
        ),
        SketchRow(
          label: l10n.stNotifications,
          trailing: _notificationsOn == null
              ? null
              : SettingsValue(_notificationsOn! ? l10n.stOn : l10n.stOff),
          chevron: true,
          onTap: _onNotificationsTap,
        ),
        SketchRow(
          label: l10n.stComeBackNudge,
          subtitle: l10n.stComeBackNudgeSubtitle,
          onTap: () => _setNudge(!_nudgeOn),
          trailing: SketchToggle(
            value: _nudgeOn,
            semanticLabel: l10n.stComeBackNudge,
            onChanged: _setNudge,
          ),
        ),
        if (SettingsGeneralGroup.showWidgetRow)
          SketchRow(
            label: l10n.stHomeWidget,
            subtitle: l10n.stHomeWidgetSubtitle,
            onTap: _addWidget,
          ),
      ],
    );
  }
}

/// NOTES: folders, archive, trash, sync and importing a note.
class SettingsNotesGroup extends StatelessWidget {
  const SettingsNotesGroup({super.key});

  /// True while the import picker is open; see [_importNote].
  static bool _picking = false;

  Future<void> _importNote(BuildContext context) async {
    PinpointHaptics.medium();
    final l10n = AppL10n.of(context);
    // file_picker 12 returns a list from pickFiles() and defaults
    // allowMultiple to true; pickFile() is the single-selection API, which is
    // what importing one note actually wants.
    // A second tap while the system picker is still opening threw
    // PlatformException(already_active) uncaught (Crashlytics, 3.2.2-4.3.2).
    if (_picking) return;
    _picking = true;
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['pinpoint-note'],
      );
    } on PlatformException catch (e) {
      debugPrint('⚠️ [Settings] Import picker failed: ${e.code}');
      return;
    } finally {
      _picking = false;
    }
    if (picked == null) return;
    final path = picked.path;
    if (path == null) return;

    // Android's system picker does not reliably honor allowedExtensions, so
    // users can select any file. Guard against non-.pinpoint-note files (e.g.
    // an audio recording) whose binary contents can't be decoded as UTF-8.
    // file_picker 12 dropped PlatformFile.extension; `name` carries the
    // extension, and it survives Android's SAF copy better than the temp
    // `path` does, so it is checked first.
    final isValidExtension =
        picked.name.toLowerCase().endsWith('.pinpoint-note') ||
            path.toLowerCase().endsWith('.pinpoint-note');
    if (!isValidExtension) {
      if (context.mounted) {
        PinpointHaptics.error();
        showErrorToast(
          context: context,
          title: l10n.setUnsupportedFile,
          description: l10n.setUnsupportedFileBody,
        );
      }
      return;
    }
    try {
      final jsonString = await File(path).readAsString();
      await DriftNoteService.importNoteFromJson(jsonString);
      if (context.mounted) {
        PinpointHaptics.success();
        showSuccessToast(
          context: context,
          title: l10n.setNoteImported,
          description: l10n.setNoteImportedBody,
        );
      }
    } catch (e) {
      if (context.mounted) {
        PinpointHaptics.error();
        showErrorToast(
          context: context,
          title: l10n.setImportFailed,
          description: l10n.setUnsupportedFileBody,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    void go(String route) {
      PinpointHaptics.medium();
      AppNavigation.router.push(route);
    }

    return SketchGroup(
      children: [
        SketchRow(
          icon: Icons.folder_outlined,
          label: l10n.stMyFolders,
          onTap: () => go('/my-folders'),
        ),
        SketchRow(
          icon: Icons.archive_outlined,
          label: l10n.setArchive,
          onTap: () => go(ArchiveScreen.kRouteName),
        ),
        SketchRow(
          icon: Icons.delete_outline_rounded,
          label: l10n.setTrash,
          onTap: () => go(TrashScreen.kRouteName),
        ),
        SketchRow(
          icon: Icons.sync_rounded,
          label: l10n.syncTitle,
          onTap: () => go(SyncScreen.kRouteName),
        ),
        SketchRow(
          icon: Icons.add_to_drive_rounded,
          label: l10n.bkTitle,
          subtitle: l10n.bkRowSubtitle,
          onTap: () => go(BackupScreen.kRouteName),
        ),
        SketchRow(
          icon: Icons.file_upload_outlined,
          label: l10n.stImportNote,
          subtitle: l10n.setImportNoteSubtitle,
          onTap: () => _importNote(context),
        ),
      ],
    );
  }
}

/// HELP & LEGAL: tutorial, rating, terms and the About sheet with version.
class SettingsHelpGroup extends StatefulWidget {
  const SettingsHelpGroup({super.key});

  @override
  State<SettingsHelpGroup> createState() => _SettingsHelpGroupState();
}

class _SettingsHelpGroupState extends State<SettingsHelpGroup> {
  String? _version;

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _version = info.version);
    }).catchError((_) {});
  }

  Future<void> _replayTutorial() async {
    PinpointHaptics.medium();
    // Return to the home screen first (settings is a pushed route); the
    // service shows the tour from home, as this context is about to go.
    Navigator.of(context).pop();
    await WalkthroughService().replay();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    return SketchGroup(
      children: [
        SketchRow(
          label: l10n.stReplayTutorial,
          onTap: _replayTutorial,
        ),
        SketchRow(
          label: l10n.setRateApp,
          onTap: () {
            PinpointHaptics.medium();
            AppReviewService().openStoreListing();
          },
        ),
        SketchRow(
          label: l10n.stTermsPrivacy,
          onTap: () {
            PinpointHaptics.medium();
            AppNavigation.router.push(TermsAcceptanceScreen.kRouteName);
          },
        ),
        SketchRow(
          label: l10n.setAboutApp,
          trailing: _version == null
              ? null
              : SettingsValue(l10n.stVersionShort(_version!)),
          chevron: true,
          onTap: () {
            PinpointHaptics.medium();
            showSettingsAboutSheet(context);
          },
        ),
      ],
    );
  }
}

/// Debug-build tools. English by design, like the debug screens they open.
/// Administration lives in the backend's web dashboard, not in the app.
class SettingsDeveloperGroup extends StatelessWidget {
  const SettingsDeveloperGroup({super.key});

  static bool visible(BuildContext context) => kDebugMode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final authenticated = context.read<BackendAuthService>().isAuthenticated;

    return SketchGroup(
      children: [
        if (kDebugMode && authenticated)
          SketchRow(
            icon: Icons.bug_report_outlined,
            label: l10n.setSyncDebug,
            subtitle: l10n.setSyncDebugSubtitle,
            onTap: () {
              PinpointHaptics.medium();
              AppNavigation.router.push(SyncDebugScreen.kRouteName);
            },
          ),
        if (kDebugMode)
          SketchRow(
            icon: Icons.notifications_active_outlined,
            label: l10n.setTestNotification,
            subtitle: l10n.setTestNotificationSubtitle,
            onTap: () async {
              PinpointHaptics.medium();
              try {
                await FirebaseNotificationService().sendTestNotification();
                if (context.mounted) {
                  showSuccessToast(
                    context: context,
                    title: l10n.setTestNotification,
                    description: l10n.setCheckNotificationTray,
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  showErrorToast(
                    context: context,
                    title: l10n.setFailedTitle,
                    description: e.toString(),
                  );
                }
              }
            },
          ),
        if (kDebugMode)
          SketchRow(
            icon: Icons.warning_amber_rounded,
            label: l10n.setTestCrash,
            subtitle: l10n.setTestCrashSubtitle,
            onTap: () {
              PinpointHaptics.medium();
              FirebaseCrashlytics.instance.crash();
            },
          ),
      ],
    );
  }
}
