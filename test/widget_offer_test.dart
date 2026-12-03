import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pinpoint/components/shared/widget_offer.dart';
import 'package:pinpoint/services/capture/home_widget_pinner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/analytics_recorder.dart';
import 'support/project_source.dart';
import 'support/sketch_harness.dart';

class FakePinner extends HomeWidgetPinner {
  FakePinner({
    this.supported = true,
    this.widgets = 0,
    this.outcome = PinOutcome.added,
  });

  final bool supported;
  int widgets;
  final PinOutcome outcome;
  int pins = 0;

  @override
  Future<bool> isPinSupported() async => supported;

  @override
  Future<int> widgetCount() async => widgets;

  @override
  Future<PinOutcome> pin() async {
    pins++;
    return outcome;
  }
}

void main() {
  group('when the offer is made', () {
    WidgetOfferDecision decide({
      bool done = false,
      int notes = 1,
      bool supported = true,
      bool hasWidget = false,
    }) =>
        WidgetOffer.decide(
            done: done,
            noteCount: notes,
            pinSupported: supported,
            hasWidget: hasWidget);

    test('right after the first note', () {
      expect(decide(), WidgetOfferDecision.offer);
    });

    test('never twice', () {
      expect(decide(done: true), WidgetOfferDecision.skip);
    });

    test('not with no notes, nor from the second note on (that moment is '
        'the notification sheet\'s)', () {
      expect(decide(notes: 0), WidgetOfferDecision.skip);
      expect(decide(notes: 2), WidgetOfferDecision.skip);
      expect(decide(notes: 40), WidgetOfferDecision.skip);
    });

    test('not for someone who already has the widget', () {
      expect(decide(hasWidget: true), WidgetOfferDecision.skip);
    });

    test('where the launcher cannot pin, it is reported but never shown', () {
      expect(decide(supported: false), WidgetOfferDecision.unsupported);
      expect(decide(supported: false, notes: 2), WidgetOfferDecision.skip);
    });
  });

  group('the sheet', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUpAll(loadSketchFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<bool?> open(WidgetTester tester, RecordingAnalyticsFacade a,
        FakePinner pinner,
        {int notes = 1}) async {
      bool? shown;
      tester.view.physicalSize = const Size(390, 844) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(sketchApp(Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            shown = await WidgetOffer.showIfNeeded(context,
                countNotes: () async => notes, analytics: a, pinner: pinner);
          },
          child: const Text('go'),
        ),
      )));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      return shown;
    }

    testWidgets('"Add" pins the widget and reports added', (tester) async {
      final a = RecordingAnalyticsFacade();
      final pinner = FakePinner();
      await open(tester, a, pinner);
      expect(find.byType(WidgetOfferSheet), findsOneWidget);
      expect(find.text('Add widget'), findsOneWidget);

      await tester.tap(find.text('Add widget'));
      await tester.pumpAndSettle();

      expect(pinner.pins, 1);
      expect(a.names, ['widget_offer_shown', 'widget_offer_result']);
      expect(a.one('widget_offer_shown').params, isEmpty);
      expect(a.one('widget_offer_result').params, {'outcome': 'added'});
    });

    testWidgets('closing the launcher dialog without adding reports dismissed',
        (tester) async {
      final a = RecordingAnalyticsFacade();
      await open(tester, a, FakePinner(outcome: PinOutcome.dismissed));
      await tester.tap(find.text('Add widget'));
      await tester.pumpAndSettle();
      expect(a.one('widget_offer_result').params, {'outcome': 'dismissed'});
    });

    testWidgets('"Not now" reports dismissed, and it never comes back',
        (tester) async {
      final a = RecordingAnalyticsFacade();
      final pinner = FakePinner();
      await open(tester, a, pinner);
      await tester.tap(find.text('Not Now'));
      await tester.pumpAndSettle();

      expect(pinner.pins, 0);
      expect(a.one('widget_offer_result').params, {'outcome': 'dismissed'});

      final again = RecordingAnalyticsFacade();
      expect(await open(tester, again, pinner), isFalse);
      expect(find.byType(WidgetOfferSheet), findsNothing);
      expect(again.events, isEmpty);
    });

    testWidgets('a tap outside is "not now"', (tester) async {
      final a = RecordingAnalyticsFacade();
      await open(tester, a, FakePinner());
      await tester.tapAt(const Offset(195, 20));
      await tester.pumpAndSettle();
      expect(find.byType(WidgetOfferSheet), findsNothing);
      expect(a.one('widget_offer_result').params, {'outcome': 'dismissed'});
    });

    testWidgets('unsupported: no sheet, reported once, so the next moment '
        'can go to another prompt', (tester) async {
      final a = RecordingAnalyticsFacade();
      final pinner = FakePinner(supported: false);
      expect(await open(tester, a, pinner), isFalse);
      expect(find.byType(WidgetOfferSheet), findsNothing);
      expect(a.names, ['widget_offer_result']);
      expect(a.one('widget_offer_result').params, {'outcome': 'unsupported'});

      final again = RecordingAnalyticsFacade();
      expect(await open(tester, again, pinner), isFalse);
      expect(again.events, isEmpty);
    });

    testWidgets('the second note never sees it', (tester) async {
      final a = RecordingAnalyticsFacade();
      expect(await open(tester, a, FakePinner(), notes: 2), isFalse);
      expect(find.byType(WidgetOfferSheet), findsNothing);
      expect(a.events, isEmpty);
    });

    for (final b in Brightness.values) {
      testWidgets('looks right in ${b.name}', (tester) async {
        tester.view.physicalSize = const Size(390, 760) * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(sketchApp(
            const Align(
                alignment: Alignment.bottomCenter, child: WidgetOfferSheet()),
            brightness: b));
        await tester.pumpAndSettle();
        await expectLater(find.byType(MaterialApp),
            matchesGoldenFile('goldens/widget_offer_${b.name}.png'));
      });
    }

    testWidgets('fits in Arabic, right to left', (tester) async {
      tester.view.physicalSize = const Size(360, 760) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(sketchApp(
          const Align(
              alignment: Alignment.bottomCenter, child: WidgetOfferSheet()),
          locale: const Locale('ar')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  test('the shell asks for the widget before the notification sheet, and '
      'the notification sheet only when the offer did not show', () {
    final source = readProjectFile(
        'lib/navigation/bottom-navigation/bottom_navigation_layout.dart');
    final offer = source.indexOf('WidgetOffer.showIfNeeded(context)');
    final notif = source.indexOf('NotificationPrompt.showIfNeeded(context)');
    expect(offer, isNonNegative);
    expect(notif, greaterThan(offer));
    expect(source,
        contains('if (await WidgetOffer.showIfNeeded(context) || !mounted) return;'));
  });
}
