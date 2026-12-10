import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pinpoint/components/settings/settings_more_groups.dart';
import 'package:pinpoint/components/shared/widget_offer.dart';
import 'package:pinpoint/design_system/design_system.dart';
import 'package:pinpoint/service_locators/init_service_locators.dart';
import 'package:pinpoint/services/analytics/analytics_facade.dart';
import 'package:pinpoint/services/capture/home_widget_pinner.dart';
import 'package:pinpoint/services/locale_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/analytics_recorder.dart';
import 'support/sketch_harness.dart';

class FakePinner extends HomeWidgetPinner {
  FakePinner({this.supported = true, this.outcome = PinOutcome.added});

  final bool supported;
  final PinOutcome outcome;
  int pins = 0;

  @override
  Future<bool> isPinSupported() async => supported;

  @override
  Future<PinOutcome> pin() async {
    pins++;
    return outcome;
  }
}

/// The home screen widget is offered from Settings only (Dec 2026: the sheet
/// after the first note was dismissed 11 times out of 11).
void main() {
  group('adding from Settings', () {
    test('pins the widget and reports it, tagged as Settings', () async {
      final a = RecordingAnalyticsFacade();
      final pinner = FakePinner();
      final outcome =
          await WidgetOffer.addFromSettings(analytics: a, pinner: pinner);
      expect(outcome, PinOutcome.added);
      expect(pinner.pins, 1);
      expect(a.names, ['widget_offer_shown', 'widget_offer_result']);
      expect(a.one('widget_offer_shown').params, {'trigger': 'settings'});
      expect(a.one('widget_offer_result').params, {'outcome': 'added'});
    });

    test('the launcher dialog closed without adding reports dismissed',
        () async {
      final a = RecordingAnalyticsFacade();
      await WidgetOffer.addFromSettings(
          analytics: a, pinner: FakePinner(outcome: PinOutcome.dismissed));
      expect(a.one('widget_offer_result').params, {'outcome': 'dismissed'});
    });

    test('a launcher that cannot pin is not asked, and is reported', () async {
      final a = RecordingAnalyticsFacade();
      final pinner = FakePinner(supported: false);
      final outcome =
          await WidgetOffer.addFromSettings(analytics: a, pinner: pinner);
      expect(outcome, PinOutcome.unsupported);
      expect(pinner.pins, 0);
      expect(a.one('widget_offer_result').params, {'outcome': 'unsupported'});
    });
  });

  group('the Settings rows', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      if (getIt.isRegistered<AnalyticsFacade>()) {
        getIt.unregister<AnalyticsFacade>();
      }
      getIt.registerSingleton<AnalyticsFacade>(RecordingAnalyticsFacade());
    });
    tearDown(() {
      getIt.unregister<AnalyticsFacade>();
      SettingsGeneralGroup.showWidgetRow = false;
    });

    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 1000) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider(
        create: (_) => LocaleController(),
        child: sketchApp(
            const SingleChildScrollView(child: SettingsGeneralGroup())),
      ));
      await tester.pump();
    }

    testWidgets(
        'notifications, the come-back reminder (off by default) and '
        'the widget row on Android', (tester) async {
      SettingsGeneralGroup.showWidgetRow = true;
      await pump(tester);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Come-back reminder'), findsOneWidget);
      expect(tester.widget<SketchToggle>(find.byType(SketchToggle)).value,
          isFalse);
      expect(find.text('Add home screen widget'), findsOneWidget);
    });

    testWidgets('no widget row where there is no widget (iOS)', (tester) async {
      SettingsGeneralGroup.showWidgetRow = false;
      await pump(tester);
      expect(find.text('Add home screen widget'), findsNothing);
    });

    testWidgets(
        'where pinning is impossible, the row explains how to add it '
        'by hand', (tester) async {
      // The test host is not Android, so the real pinner answers unsupported.
      SettingsGeneralGroup.showWidgetRow = true;
      await pump(tester);
      await tester.tap(find.text('Add home screen widget'));
      await tester.pump();
      final a = getIt<AnalyticsFacade>() as RecordingAnalyticsFacade;
      expect(a.one('widget_offer_result').params, {'outcome': 'unsupported'});
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Add it from your home screen'), findsOneWidget);
      // Let the toast time out.
      await tester.pump(const Duration(seconds: 10));
    });
  });
}
