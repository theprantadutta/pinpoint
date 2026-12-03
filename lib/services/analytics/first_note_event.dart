import 'package:shared_preferences/shared_preferences.dart';

import 'analytics_facade.dart';

/// Coarse time from the first note to the second, for `second_note_created`:
/// '0-1' | '1-24' | '24-48' | '48+' hours. A closed set; a clock that went
/// backwards reads as '0-1'.
String hoursSinceFirstBucket(Duration sinceFirst) {
  final hours = sinceFirst.inMinutes / 60;
  if (hours < 1) return '0-1';
  if (hours < 24) return '1-24';
  if (hours < 48) return '24-48';
  return '48+';
}

/// Reports first_note_created once, for the first note after onboarding, and
/// then second_note_created once, for the note after that.
///
/// Finishing onboarding arms it, so people who were already using the app when
/// this shipped never report a "first" (or "second") note. A reinstall goes
/// through onboarding again and counts as a new start.
///
/// The second note is the habit line: accounts with two or more notes keep
/// about ten times as many people at day 30 as accounts with none.
class FirstNoteEvent {
  FirstNoteEvent._();

  static const String pendingKey = 'first_note_event_pending';
  static const String blankNoteKey = 'first_note_blank_note_pending';

  /// When the first note was reported; present means the second is pending.
  static const String firstNoteAtKey = 'first_note_created_at_ms';

  static Future<void> arm(SharedPreferences prefs) async {
    await prefs.setBool(pendingKey, true);
    await prefs.setBool(blankNoteKey, true);
  }

  /// Whether to open a blank note on arriving home after onboarding, so a new
  /// person starts writing instead of facing an empty notebook. True at most
  /// once, and never for someone whose notes came back with their account.
  static Future<bool> takeBlankNote({
    required Future<bool> Function() hasNotes,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(blankNoteKey) ?? false)) return false;
    await prefs.remove(blankNoteKey);
    return !await hasNotes();
  }

  /// Called for every new note. The first after onboarding reports
  /// first_note_created and starts the clock; the next one reports
  /// second_note_created with the time between them, bucketed.
  static Future<void> reportIfPending(
    AnalyticsFacade analytics, {
    required String noteType,
    DateTime? now,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final at = now ?? DateTime.now();
    if (prefs.getBool(pendingKey) ?? false) {
      await prefs.remove(pendingKey);
      await prefs.setInt(firstNoteAtKey, at.millisecondsSinceEpoch);
      await analytics.trackFirstNoteCreated(noteType: noteType);
      return;
    }
    final firstMs = prefs.getInt(firstNoteAtKey);
    if (firstMs == null) return;
    await prefs.remove(firstNoteAtKey);
    final first = DateTime.fromMillisecondsSinceEpoch(firstMs);
    await analytics.trackSecondNoteCreated(
        hoursSinceFirstBucket: hoursSinceFirstBucket(at.difference(first)));
  }
}
