import '../../service_locators/init_service_locators.dart';
import '../../services/analytics/analytics_facade.dart';
import '../../services/capture/home_widget_pinner.dart';

/// "Add home screen widget", from Settings.
///
/// **No automatic offer (Dec 2026).** 4.4.2 opened a sheet offering the
/// widget right after the first note; it was dismissed 11 times out of 11 in
/// its first week. The widget is a feature people choose, so it lives in
/// Settings only, as a row that asks the launcher to pin it
/// (`AppWidgetManager.requestPinAppWidget`); the launcher shows its own
/// confirmation. The row is Android-only (iOS has no widget yet); where the
/// launcher cannot pin from the app, Settings explains how to add it by hand.
class WidgetOffer {
  WidgetOffer._();

  /// Asks the launcher to pin the widget and reports how it ended. Returns
  /// the outcome so Settings can explain an unsupported launcher.
  static Future<PinOutcome> addFromSettings({
    AnalyticsFacade? analytics,
    HomeWidgetPinner pinner = const HomeWidgetPinner(),
  }) async {
    analytics ??= getIt<AnalyticsFacade>();
    analytics.trackWidgetOfferShown(trigger: 'settings');
    final outcome = await pinner.isPinSupported()
        ? await pinner.pin()
        : PinOutcome.unsupported;
    analytics.trackWidgetOfferResult(outcome: outcome.name);
    return outcome;
  }
}
