import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pinpoint/generated/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../design_system/design_system.dart';
import '../../service_locators/init_service_locators.dart';
import '../../services/analytics/analytics_facade.dart';
import '../../services/capture/home_widget_pinner.dart';
import '../../services/drift_note_service.dart';

enum WidgetOfferDecision {
  /// Show the sheet.
  offer,

  /// It would be due, but the launcher cannot pin a widget from the app (or
  /// this is iOS). Reported once as such, never shown.
  unsupported,

  /// Not now, and nothing to report.
  skip,
}

/// "Add Pinpoint to your home screen", offered once, never again.
///
/// **When.** Back on the home shell right after the first note is saved (the
/// same success moment as the notification sheet, which waits for the second
/// note). One prompt per moment: the shell asks this first, and only falls
/// through to the notification sheet and the review prompt when it did not
/// show.
///
/// **What.** "Add" asks the launcher to pin the quick-capture widget
/// (`AppWidgetManager.requestPinAppWidget`); the launcher shows its own
/// confirmation. Where it cannot (older Android, a launcher without pinning,
/// iOS) the sheet is never shown. Someone who already has the widget is not
/// asked.
class WidgetOffer {
  WidgetOffer._();

  /// Set once the offer has been made, or found unsupported.
  static const String doneKey = 'widget_offer_done';

  /// Pure: what to do at a note-saved moment. [noteCount] is the number of
  /// notes now, so 1 means the note just saved was the first.
  static WidgetOfferDecision decide({
    required bool done,
    required int noteCount,
    required bool pinSupported,
    required bool hasWidget,
  }) {
    if (done || noteCount != 1 || hasWidget) return WidgetOfferDecision.skip;
    if (!pinSupported) return WidgetOfferDecision.unsupported;
    return WidgetOfferDecision.offer;
  }

  /// Shows the sheet if [decide] says so. Returns whether it was shown, so
  /// the caller does not stack another prompt on the same moment.
  static Future<bool> showIfNeeded(
    BuildContext context, {
    Future<int> Function()? countNotes,
    AnalyticsFacade? analytics,
    HomeWidgetPinner pinner = const HomeWidgetPinner(),
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(doneKey) ?? false) return false;
      final count = await (countNotes ?? DriftNoteService.countNotes)();
      // Platform calls only when the note count could make it due.
      if (count != 1) return false;
      final decision = decide(
        done: false,
        noteCount: count,
        pinSupported: await pinner.isPinSupported(),
        hasWidget: await pinner.widgetCount() > 0,
      );
      if (decision == WidgetOfferDecision.skip) return false;

      analytics ??= getIt<AnalyticsFacade>();
      if (decision == WidgetOfferDecision.unsupported) {
        await prefs.setBool(doneKey, true);
        analytics.trackWidgetOfferResult(outcome: 'unsupported');
        return false;
      }

      if (!context.mounted) return false;
      // Another screen opened meanwhile (a tap on New note): not on top of it.
      if (!(ModalRoute.isCurrentOf(context) ?? true)) return false;

      // Done as soon as it is seen, so a kill mid-sheet never repeats it.
      await prefs.setBool(doneKey, true);
      analytics.trackWidgetOfferShown();
      if (!context.mounted) return true;

      // Dismissible: a drag or a tap outside is "not now" (null).
      final add = await showSketchSheet<bool>(
        context: context,
        builder: (_) => const WidgetOfferSheet(),
      );
      if (add != true) {
        analytics.trackWidgetOfferResult(outcome: PinOutcome.dismissed.name);
        return true;
      }
      // The launcher's dialog takes as long as the person does; nothing else
      // waits for it.
      final reporter = analytics;
      unawaited(pinner
          .pin()
          .then((outcome) =>
              reporter.trackWidgetOfferResult(outcome: outcome.name))
          .catchError((Object e) {
        debugPrint('❌ [WidgetOffer] pin failed: $e');
      }));
      return true;
    } catch (e) {
      debugPrint('❌ [WidgetOffer] failed: $e');
      return false;
    }
  }
}

/// The sheet body. Public for widget tests; pops `true` for "Add".
class WidgetOfferSheet extends StatelessWidget {
  const WidgetOfferSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final s = context.sketch;
    final t = context.type;

    return SketchSheet(
      scrollable: false,
      titleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          const _WidgetPreview(),
          const SizedBox(height: 22),
          Semantics(
            header: true,
            label: HighlightedText.plain(l10n.widgetOfferTitle),
            child: ExcludeSemantics(
              child: HighlightedText(l10n.widgetOfferTitle, style: t.emptyTitle),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.widgetOfferBody,
            style: t.bodyRegular.copyWith(fontSize: 14, color: s.muted),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillButton(
            label: l10n.widgetOfferAdd,
            icon: Icons.add_to_home_screen_rounded,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          const SizedBox(height: 10),
          PillButton.secondary(
            label: l10n.homeNotNow,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}

/// The widget as it sits on the home screen: one card, three buttons (note,
/// checklist, voice), the same three as `quick_capture_widget.xml`.
class _WidgetPreview extends StatelessWidget {
  const _WidgetPreview();

  @override
  Widget build(BuildContext context) {
    final s = context.sketch;
    return ExcludeSemantics(
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: s.surface,
            borderRadius: BorderRadius.circular(SketchRadius.card),
            border: Border.all(color: s.outline, width: SketchStroke.outline),
            boxShadow: SketchShadows.sticker(4),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StickerTile(
                  color: SketchPastels.yellow,
                  size: 48,
                  angle: -6,
                  icon: Icons.notes_rounded),
              SizedBox(width: 16),
              StickerTile(
                  color: SketchPastels.mint,
                  size: 48,
                  angle: 5,
                  icon: Icons.check_rounded),
              SizedBox(width: 16),
              StickerTile(
                  color: SketchPastels.sky,
                  size: 48,
                  angle: -4,
                  icon: Icons.mic_none_rounded),
            ],
          ),
        ),
      ),
    );
  }
}
