import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:pinpoint/generated/l10n/app_localizations.dart';

import '../../components/onboarding/whats_new_sheet.dart';
import '../../components/shared/app_update_prompt.dart';
import '../../service_locators/init_service_locators.dart';
import '../../services/analytics/analytics_facade.dart';
import '../../services/analytics/app_return_event.dart';
import '../../design_system/design_system.dart';
import '../../screens/settings_screen.dart';
import '../../services/update/app_release_service.dart';
import '../../services/update/in_app_update_service.dart';
import '../../services/walkthrough_service.dart';
import '../../walkthrough/walkthrough_keys.dart';
import '../app_shell_scope.dart';
import '../keep_drawer.dart';
import '../new_note.dart';
import '../../services/come_back_nudge.dart';
import '../../services/capture/capture_inbox.dart';
import '../../services/analytics/first_note_event.dart';
import '../../services/drift_note_service.dart';
import '../../services/app_review_service.dart';
import '../../services/note_saved_moment.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app shell around the Home / Notes / Todos branches.
///
/// Under 840dp (phones, tablets in portrait) the floating Sketchbook dock
/// (Home, Notes, Create, Todos, Settings) and a modal drawer. Wider, the dock
/// gives way to the list | editor split; from 1200dp the drawer is pinned as
/// a sidebar with its own New note button.
class BottomNavigationLayout extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  const BottomNavigationLayout({
    super.key,
    required this.navigationShell,
  });

  @override
  State<BottomNavigationLayout> createState() => _BottomNavigationLayoutState();
}

class _BottomNavigationLayoutState extends State<BottomNavigationLayout> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _introsFinished = false;
  bool _followingUp = false;
  GoRouterDelegate? _routerDelegate;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    CaptureInbox.pending.addListener(_openCapture);
    // Records first use (for the review prompt) and reports app_return.
    _reportReturn();
    _lifecycle = AppLifecycleListener(onResume: _reportReturn);
    NoteSavedMoment.pending.addListener(_maybeFollowUp);
    NoteSavedMoment.editorClosed.addListener(_maybeFollowUp);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshNudge();
      _runIntros();
    });
  }

  /// The opt-in come-back reminder (Settings) moves two days out from every
  /// start; a one-off one from the old sheet is dropped once they are back.
  void _refreshNudge() {
    if (!mounted) return;
    final l10n = AppL10n.of(context);
    unawaited(
        ComeBackNudge.refresh(title: l10n.nudgeTitle, body: l10n.nudgeBody)
            .catchError((Object e) {
      debugPrint('⚠️ come-back reminder not refreshed: $e');
    }));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    CaptureInbox.setShortcuts(AppL10n.of(context));
    // Popping the editor notifies the router; that is when we are home again.
    final delegate = GoRouter.maybeOf(context)?.routerDelegate;
    if (delegate != _routerDelegate) {
      _routerDelegate?.removeListener(_maybeFollowUp);
      _routerDelegate = delegate?..addListener(_maybeFollowUp);
    }
  }

  /// On every start and every return to the foreground: a new day bucket
  /// since first use is reported once (see [AppReturnEvent]).
  void _reportReturn() {
    unawaited(SharedPreferences.getInstance()
        .then((prefs) => AppReturnEvent.reportIfDue(
            prefs, getIt<AnalyticsFacade>(),
            now: DateTime.now()))
        .catchError((Object e) {
      debugPrint('⚠️ app_return not reported: $e');
      return null;
    }));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    CaptureInbox.pending.removeListener(_openCapture);
    NoteSavedMoment.pending.removeListener(_maybeFollowUp);
    NoteSavedMoment.editorClosed.removeListener(_maybeFollowUp);
    _routerDelegate?.removeListener(_maybeFollowUp);
    super.dispose();
  }

  /// Waits for the intros, so no sheet opens on top of the note.
  void _openCapture() {
    if (!_introsFinished || !mounted) return;
    final capture = CaptureInbox.take();
    if (capture != null) NewNote.openCapture(context, capture);
  }

  /// After a success: a new note saved in the full-screen editor, and the
  /// shell is the current route again. Runs once per moment, never during
  /// the intros. The only follow-up is the review prompt (see
  /// [AppReviewService]); the widget and notifications are offered in
  /// Settings only, never pushed after a note (Dec 2026).
  void _maybeFollowUp() {
    if (!_introsFinished || _followingUp || !mounted) return;
    // A replayed tour (Settings) is not part of the intro chain.
    if (WalkthroughService().isShowing) return;
    if (!NoteSavedMoment.pending.value) return;
    if (!(ModalRoute.isCurrentOf(context) ?? false)) return;
    unawaited(_followUp());
  }

  Future<void> _followUp() async {
    _followingUp = true;
    NoteSavedMoment.take();
    try {
      // Let the editor's exit transition finish first.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      if (!mounted) return;
      if (!(ModalRoute.isCurrentOf(context) ?? false)) {
        // Somewhere else already (another note, settings): keep the moment.
        NoteSavedMoment.noteCreated();
        return;
      }
      await AppReviewService().maybeRequestReview();
    } finally {
      _followingUp = false;
    }
  }

  /// First-frame intros, strictly one after the other so they never stack:
  /// the one-time What's-new sheet (people upgrading from an older
  /// onboarding), a blank note for someone new, and then the walkthrough
  /// (whose service persists its own completion). A brand-new install
  /// records the current onboarding version as it finishes onboarding, so it
  /// skips the What's-new sheet, and meets the walkthrough only after leaving
  /// that first note. The notification ask is not an intro: it waits for a
  /// later note (see [_maybeFollowUp]).
  Future<void> _runIntros() async {
    if (!mounted) return;
    // Android: Play's in-app update, flexible by default. It never blocks
    // this chain — the download runs while the user writes and the pill
    // above the dock offers the restart.
    unawaited(InAppUpdateService().checkForUpdate());
    // iOS: the App Store has no in-app update API, so the version to compare
    // against comes from our backend. First in the chain, because a
    // required update outranks every intro behind it. Returns at once on
    // Android, in debug, and offline.
    final prompt = await AppReleaseService().check();
    if (!mounted) return;
    await showAppUpdatePrompt(context, prompt);
    if (!mounted) return;
    await WhatsNewSheet.showIfNeeded(context);
    if (!mounted) return;
    if (CaptureInbox.pending.value == null &&
        await FirstNoteEvent.takeBlankNote(
            hasNotes: DriftNoteService.hasAnyNote)) {
      if (!mounted) return;
      await NewNote.open(context);
    }
    if (!mounted) return;
    await WalkthroughService().showWalkthroughIfNeeded(context);
    // The tour's overlay returns at once; nothing else may open over it
    // (the widget offer did, on the A24).
    await WalkthroughService().whenDismissed();
    if (!mounted) return;
    _introsFinished = true;
    _openCapture();
    _maybeFollowUp();
  }

  void _goBranch(int index) {
    widget.navigationShell.goBranch(
      index,
      // Re-selecting the current tab returns it to its root.
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  Future<bool> _onBackButtonPressed() async {
    // Close the drawer first, like any other modal. Checked before
    // canPop(): an open drawer is local history, so canPop() reports true.
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      _scaffoldKey.currentState!.closeDrawer();
      return true;
    }

    // Let pushed screens (editor, archive, etc.) handle their own back.
    if (Navigator.of(context).canPop()) return false;

    // From another tab, back returns home before it offers to exit.
    if (widget.navigationShell.currentIndex != 0) {
      _goBranch(0);
      return true;
    }

    final l10n = AppL10n.of(context);
    final shouldExit = await showSketchConfirm(
      context: context,
      title: l10n.exitAreYouSure,
      message: l10n.exitConfirmBody,
      confirmLabel: l10n.commonYes,
      cancelLabel: l10n.commonNo,
      destructive: false,
    );
    if (shouldExit) {
      SystemChannels.platform.invokeMethod('SystemNavigator.pop');
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    // Phones and small tablets (< 840dp, e.g. a tablet in portrait) get the
    // dock and a modal drawer. Wider screens switch to the list | editor
    // split, where a floating dock would sit on the editor's toolbar; the
    // sidebar is pinned only once there is room for it beside both panes.
    final width = MediaQuery.sizeOf(context).width;
    final showDock = width < 840;
    final pinnedDrawer = width >= 1200;
    final branch = widget.navigationShell.currentIndex;

    final dock = SketchDock(
      currentIndex: branch,
      createLabel: l10n.dockNewNote,
      createKey: WalkthroughKeys.fabKey,
      onCreate: () => NewNote.open(context),
      onCreateLongPress: () => NewNote.showChooser(context),
      onSelect: (i) {
        if (i == 3) {
          context.push(SettingsScreen.kRouteName);
        } else {
          _goBranch(i);
        }
      },
      items: [
        SketchDockItem(
          icon: Icons.home_outlined,
          activeIcon: Icons.home_rounded,
          label: l10n.navHome,
        ),
        SketchDockItem(
          icon: Icons.folder_outlined,
          activeIcon: Icons.folder_rounded,
          label: l10n.navNotes,
        ),
        SketchDockItem(
          icon: Icons.check_box_outlined,
          activeIcon: Icons.check_box_rounded,
          label: l10n.todosTitle,
        ),
        SketchDockItem(
          icon: Icons.person_outline_rounded,
          label: l10n.navSettings,
          targetKey: WalkthroughKeys.navSettingsKey,
        ),
      ],
    );

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    // Above the dock where there is one, near the bottom edge otherwise.
    final updatePill = PositionedDirectional(
      start: SketchSpace.screenX,
      end: SketchSpace.screenX,
      bottom: bottomInset + (showDock ? SketchSpace.dockClearance : 24),
      child: const Center(child: UpdateReadyPill()),
    );

    final body = pinnedDrawer
        ? Row(
            children: [
              const KeepDrawer(permanent: true),
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: widget.navigationShell),
                    updatePill,
                  ],
                ),
              ),
            ],
          )
        : Stack(
            children: [
              Positioned.fill(child: widget.navigationShell),
              if (showDock)
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: SketchSpace.dockBottom + bottomInset,
                  child: Center(child: dock),
                ),
              updatePill,
            ],
          );

    // PopScope rather than BackButtonListener: with predictive back
    // (enableOnBackInvokedCallback, Android 14+) the OS only routes a back
    // press to Flutter when a route declares it handles it. A listener alone
    // declared nothing, so back at the shell — even with the drawer open —
    // dropped the user out of the app. The drawer still closes first: the
    // Scaffold registers it as local history on this route.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBackButtonPressed();
      },
      child: AppShellScope(
        currentBranch: branch,
        goBranch: _goBranch,
        openDrawer: () => _scaffoldKey.currentState?.openDrawer(),
        hasPermanentDrawer: pinnedDrawer,
        showsDock: showDock,
        child: Scaffold(
          key: _scaffoldKey,
          resizeToAvoidBottomInset: false,
          backgroundColor: context.sketch.bg,
          drawer: pinnedDrawer ? null : const KeepDrawer(),
          drawerEnableOpenDragGesture: !pinnedDrawer,
          body: body,
        ),
      ),
    );
  }
}
