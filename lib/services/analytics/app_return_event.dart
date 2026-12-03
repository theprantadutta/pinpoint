import 'package:shared_preferences/shared_preferences.dart';

import '../app_review_service.dart';
import 'analytics_facade.dart';

/// Which return window [now] falls in, counted in calendar days since
/// [firstUse] (local time): 'd1' | 'd2-3' | 'd4-7' | 'd8-30', or null on the
/// day of first use and after day 30. A closed set.
String? appReturnDayBucket(DateTime firstUse, DateTime now) {
  // Calendar days, compared as UTC dates so a DST change cannot shift one.
  final day = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(firstUse.year, firstUse.month, firstUse.day))
      .inDays;
  if (day < 1 || day > 30) return null;
  if (day == 1) return 'd1';
  if (day <= 3) return 'd2-3';
  if (day <= 7) return 'd4-7';
  return 'd8-30';
}

/// Reports `app_return` on the first app open in each day bucket after first
/// use, at most once per bucket, so day-1 to day-30 return can be read straight
/// from events instead of from GA4's retention cohorts (which count any
/// background engagement).
///
/// First use is the review prompt's `review_first_use_ms`, recorded when the
/// home shell first starts and kept across sign-out; the buckets already
/// reported are kept with it.
class AppReturnEvent {
  AppReturnEvent._();

  static const String reportedKey = 'app_return_reported_buckets';

  /// Records first use if there is none yet, then reports the bucket [now]
  /// falls in if it has not been reported. Returns the bucket reported, if any.
  static Future<String?> reportIfDue(
    SharedPreferences prefs,
    AnalyticsFacade analytics, {
    required DateTime now,
  }) async {
    final firstUse = await AppReviewService.recordFirstUse(prefs, now: now);
    final bucket = appReturnDayBucket(firstUse, now);
    if (bucket == null) return null;
    final reported = prefs.getStringList(reportedKey) ?? const <String>[];
    if (reported.contains(bucket)) return null;
    await prefs.setStringList(reportedKey, [...reported, bucket]);
    await analytics.trackAppReturn(dayBucket: bucket);
    return bucket;
  }
}
