import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinpoint/components/shared/notification_prompt.dart';
import 'package:pinpoint/database/database.dart';
import 'package:pinpoint/service_locators/init_service_locators.dart';
import 'package:pinpoint/services/come_back_nudge.dart';
import 'package:pinpoint/services/drift_note_service.dart';
import 'package:pinpoint/services/note_saved_moment.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/analytics_recorder.dart';
import 'support/project_source.dart';

/// Notification permission is only asked for when the person does something
/// that needs it: a reminder, or Settings. Nothing asks after a saved note
/// (Dec 2026: the sheet that did got 0 opt-ins in 9 showings).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('from Settings', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('asks the system and reports the answer, tagged as Settings',
        () async {
      final a = RecordingAnalyticsFacade();
      var asked = 0;
      var openedSettings = 0;
      final on = await NotificationPrompt.enableFromSettings(
        permanentlyDenied: () async => false,
        request: () async {
          asked++;
          return true;
        },
        openSystemSettings: () async => openedSettings++,
        analytics: a,
      );
      expect(on, isTrue);
      expect(asked, 1);
      expect(openedSettings, 0);
      expect(a.names,
          ['notification_prompt_shown', 'notification_permission_result']);
      expect(a.one('notification_prompt_shown').params,
          {'attempt': 'first', 'trigger': 'settings'});
      expect(a.one('notification_permission_result').params,
          {'granted': 'true', 'outcome': 'enabled'});
    });

    test('where the system will not ask again, its settings page opens',
        () async {
      final a = RecordingAnalyticsFacade();
      var asked = 0;
      var openedSettings = 0;
      final on = await NotificationPrompt.enableFromSettings(
        permanentlyDenied: () async => true,
        request: () async {
          asked++;
          return true;
        },
        openSystemSettings: () async => openedSettings++,
        analytics: a,
      );
      expect(on, isFalse);
      expect(asked, 0);
      expect(openedSettings, 1);
      expect(a.one('notification_permission_result').params,
          {'granted': 'false', 'outcome': 'system_settings'});
    });

    test(
        'a second try on the same visit goes to the settings page, and is '
        'reported as a re-ask from the nudge switch', () async {
      SharedPreferences.setMockInitialValues(
          {NotificationPrompt.askedKey: true});
      final a = RecordingAnalyticsFacade();
      var openedSettings = 0;
      await NotificationPrompt.enableFromSettings(
        trigger: 'settings_nudge',
        useSystemSettings: true,
        permanentlyDenied: () async => false,
        request: () async => fail('the system must not be asked'),
        openSystemSettings: () async => openedSettings++,
        analytics: a,
      );
      expect(openedSettings, 1);
      expect(a.one('notification_prompt_shown').params,
          {'attempt': 'reask', 'trigger': 'settings_nudge'});
    });
  });

  group('the come-back reminder', () {
    test('is off unless turned on in Settings', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await ComeBackNudge.isEnabled(), isFalse);
      SharedPreferences.setMockInitialValues({ComeBackNudge.enabledKey: true});
      expect(await ComeBackNudge.isEnabled(), isTrue);
    });

    test('is scheduled from Settings only', () {
      final callers = [
        'lib/navigation/bottom-navigation/bottom_navigation_layout.dart',
        'lib/screens/create_note_screen_v2.dart',
        'lib/components/shared/notification_prompt.dart',
      ];
      for (final path in callers) {
        final source = readProjectFile(path);
        expect(source, isNot(contains('ComeBackNudge.setEnabled')),
            reason: path);
        expect(source, isNot(contains('ComeBackNudge.schedule(')),
            reason: path);
      }
      expect(
          readProjectFile('lib/components/settings/settings_more_groups.dart'),
          contains('ComeBackNudge.setEnabled('));
    });
  });

  group('reminders', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('notifications off: the system is asked and the answer reported',
        () async {
      final a = RecordingAnalyticsFacade();
      var asked = 0;
      final on = await NotificationPrompt.requestForReminder(
        areEnabled: () async => false,
        request: () async {
          asked++;
          return true;
        },
        analytics: a,
      );
      expect(on, isTrue);
      expect(asked, 1);
      expect(
          a.one('reminder_permission_requested').params, {'granted': 'true'});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(NotificationPrompt.askedKey), isTrue);
    });

    test('notifications already on: nothing is asked or reported', () async {
      final a = RecordingAnalyticsFacade();
      var asked = 0;
      final on = await NotificationPrompt.requestForReminder(
        areEnabled: () async => true,
        request: () async {
          asked++;
          return true;
        },
        analytics: a,
      );
      expect(on, isTrue);
      expect(asked, 0);
      expect(a.events, isEmpty);
    });

    test('the reminder editor asks before the reminder is set', () {
      final source = readProjectFile(
          'lib/components/create_note_screen/reminder_type/reminder_type_content.dart');
      final ask = source.indexOf('NotificationPrompt.requestForReminder()');
      expect(ask, isNonNegative);
      expect(
          ask,
          lessThan(source
              .indexOf('widget.onReminderDateTimeChanged(selectedDateTime)')));
    });
  });

  group('wiring', () {
    test(
        'saving a note opens neither the notification ask nor the widget '
        'offer; the review prompt is the only follow-up', () {
      final shell = readProjectFile(
          'lib/navigation/bottom-navigation/bottom_navigation_layout.dart');
      expect(shell, isNot(contains('NotificationPrompt')));
      expect(shell, isNot(contains('WidgetOffer')));
      expect(shell, isNot(contains('notification_prompt.dart')));
      expect(shell, isNot(contains('widget_offer.dart')));
      final followUp =
          shell.substring(shell.indexOf('Future<void> _followUp() async {'));
      final body = followUp.substring(0, followUp.indexOf('\n  }\n'));
      expect(body, contains('AppReviewService().maybeRequestReview()'));
      expect(body, isNot(contains('showIfNeeded')));
      expect(body, isNot(contains('showSketchSheet')));
    });

    test('the full-screen editor raises the moment on a new note', () {
      expect(readProjectFile('lib/screens/create_note_screen_v2.dart'),
          contains('if (!widget.embedded) NoteSavedMoment.noteCreated();'));
    });

    test('a moment is taken once', () {
      NoteSavedMoment.noteCreated();
      expect(NoteSavedMoment.take(), isTrue);
      expect(NoteSavedMoment.take(), isFalse);
    });
  });

  group('countNotes', () {
    late AppDatabase db;
    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      if (getIt.isRegistered<AppDatabase>()) getIt.unregister<AppDatabase>();
      getIt.registerSingleton<AppDatabase>(db);
    });
    tearDown(() async {
      getIt.unregister<AppDatabase>();
      await db.close();
    });

    test('counts every type, archived included, trash excluded', () async {
      final t = DateTime(2026, 11, 1);
      expect(await DriftNoteService.countNotes(), 0);
      await db.into(db.textNotesV2).insert(TextNotesV2Companion.insert(
          uuid: 'a', content: 'x', createdAt: t, updatedAt: t));
      await db.into(db.textNotesV2).insert(TextNotesV2Companion.insert(
          uuid: 'b',
          content: 'x',
          isArchived: const Value(true),
          createdAt: t,
          updatedAt: t));
      await db.into(db.textNotesV2).insert(TextNotesV2Companion.insert(
          uuid: 'c',
          content: 'x',
          isDeleted: const Value(true),
          createdAt: t,
          updatedAt: t));
      await db.into(db.todoListNotesV2).insert(TodoListNotesV2Companion.insert(
          uuid: 'd', createdAt: t, updatedAt: t));
      await db.into(db.reminderNotesV2).insert(ReminderNotesV2Companion.insert(
          uuid: 'e', reminderTime: t, createdAt: t, updatedAt: t));
      await db.into(db.voiceNotesV2).insert(VoiceNotesV2Companion.insert(
          uuid: 'f', audioFilePath: '/x.m4a', createdAt: t, updatedAt: t));
      expect(await DriftNoteService.countNotes(), 5);
    });
  });
}
