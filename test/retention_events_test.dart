import 'package:flutter_test/flutter_test.dart';
import 'package:pinpoint/services/analytics/app_return_event.dart';
import 'package:pinpoint/services/analytics/first_note_event.dart';
import 'package:pinpoint/services/app_review_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/analytics_recorder.dart';

void main() {
  late RecordingAnalyticsFacade analytics;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    analytics = RecordingAnalyticsFacade();
  });

  group('second_note_created', () {
    final first = DateTime(2026, 12, 3, 9);

    test('hours bucket edges', () {
      expect(hoursSinceFirstBucket(Duration.zero), '0-1');
      expect(hoursSinceFirstBucket(const Duration(minutes: 59)), '0-1');
      expect(hoursSinceFirstBucket(const Duration(hours: 1)), '1-24');
      expect(hoursSinceFirstBucket(const Duration(hours: 23, minutes: 59)),
          '1-24');
      expect(hoursSinceFirstBucket(const Duration(hours: 24)), '24-48');
      expect(hoursSinceFirstBucket(const Duration(hours: 47, minutes: 59)),
          '24-48');
      expect(hoursSinceFirstBucket(const Duration(hours: 48)), '48+');
      expect(hoursSinceFirstBucket(const Duration(days: 90)), '48+');
      // A clock set back between the two notes.
      expect(hoursSinceFirstBucket(const Duration(hours: -3)), '0-1');
    });

    test('the note after the first is reported once, with the gap bucketed',
        () async {
      await FirstNoteEvent.arm(await SharedPreferences.getInstance());

      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'text', now: first);
      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'voice', now: first.add(const Duration(hours: 30)));
      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'text', now: first.add(const Duration(hours: 50)));

      expect(analytics.names, ['first_note_created', 'second_note_created']);
      expect(analytics.one('second_note_created').params,
          {'hours_since_first_bucket': '24-48'});
    });

    test('carries no note type or content, only the bucket', () async {
      await FirstNoteEvent.arm(await SharedPreferences.getInstance());
      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'text', now: first);
      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'todo', now: first.add(const Duration(minutes: 5)));
      expect(analytics.one('second_note_created').params.keys,
          ['hours_since_first_bucket']);
      expect(analytics.one('second_note_created').params.values.single, '0-1');
    });

    test('someone who never went through onboarding reports neither',
        () async {
      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'text', now: first);
      await FirstNoteEvent.reportIfPending(analytics,
          noteType: 'text', now: first.add(const Duration(hours: 2)));
      expect(analytics.events, isEmpty);
    });
  });

  group('app_return', () {
    final firstUse = DateTime(2026, 12, 3, 22, 30);

    test('day buckets count calendar days since first use', () {
      String? b(DateTime now) => appReturnDayBucket(firstUse, now);
      expect(b(DateTime(2026, 12, 3, 23, 59)), isNull);
      // Ten minutes later, but the next day.
      expect(b(DateTime(2026, 12, 4, 0, 1)), 'd1');
      expect(b(DateTime(2026, 12, 4, 23)), 'd1');
      expect(b(DateTime(2026, 12, 5)), 'd2-3');
      expect(b(DateTime(2026, 12, 6, 12)), 'd2-3');
      expect(b(DateTime(2026, 12, 7)), 'd4-7');
      expect(b(DateTime(2026, 12, 10)), 'd4-7');
      expect(b(DateTime(2026, 12, 11)), 'd8-30');
      expect(b(DateTime(2027, 1, 2)), 'd8-30');
      expect(b(DateTime(2027, 1, 3)), isNull);
      // A clock set before first use.
      expect(b(DateTime(2026, 12, 1)), isNull);
    });

    test('reported once per bucket, on the first open in it', () async {
      final prefs = await SharedPreferences.getInstance();
      await AppReviewService.recordFirstUse(prefs, now: firstUse);
      Future<String?> open(DateTime now) =>
          AppReturnEvent.reportIfDue(prefs, analytics, now: now);

      expect(await open(DateTime(2026, 12, 3, 23)), isNull);
      expect(await open(DateTime(2026, 12, 4, 8)), 'd1');
      expect(await open(DateTime(2026, 12, 4, 20)), isNull);
      expect(await open(DateTime(2026, 12, 5, 8)), 'd2-3');
      expect(await open(DateTime(2026, 12, 6, 8)), isNull);
      // Skipping d4-7 entirely.
      expect(await open(DateTime(2026, 12, 20)), 'd8-30');
      expect(await open(DateTime(2026, 12, 21)), isNull);

      expect([for (final e in analytics.all('app_return')) e.params], [
        {'day_bucket': 'd1'},
        {'day_bucket': 'd2-3'},
        {'day_bucket': 'd8-30'},
      ]);
    });

    test('a fresh install records first use and reports nothing that day',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 3, 10);
      expect(await AppReturnEvent.reportIfDue(prefs, analytics, now: now),
          isNull);
      expect(prefs.getInt(AppReviewService.firstUseKey),
          now.millisecondsSinceEpoch);
      expect(analytics.events, isEmpty);
    });
  });
}
