import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pinpoint/components/create_note_screen/editor_chrome.dart';
import 'package:pinpoint/constants/shared_preference_keys.dart';
import 'package:pinpoint/database/database.dart';
import 'package:pinpoint/design_system/design_system.dart';
import 'package:pinpoint/dtos/note_folder_dto.dart';
import 'package:pinpoint/generated/l10n/app_localizations.dart';
import 'package:pinpoint/service_locators/init_service_locators.dart';
import 'package:pinpoint/services/drift_note_folder_service.dart';
import 'package:pinpoint/services/locale_controller.dart';
import 'package:pinpoint/util/default_folder.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// New installs start with one folder, the default ("Random" in storage),
/// shown in the person's language. Until 4.4.1 they got five English
/// folders that filled the free plan's folder cap on day one.
void main() {
  late AppDatabase db;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    if (getIt.isRegistered<AppDatabase>()) getIt.unregister<AppDatabase>();
    getIt.registerSingleton<AppDatabase>(db);
  });

  tearDown(() async {
    getIt.unregister<AppDatabase>();
    await db.close();
  });

  Future<void> insert(String title, String uuid) =>
      db.into(db.noteFolders).insert(NoteFoldersCompanion.insert(
            uuid: uuid,
            noteFolderTitle: title,
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ));

  group('new install', () {
    test('gets exactly one folder: the default, with its stable uuid',
        () async {
      final folders =
          await DriftNoteFolderService.watchAllNoteFoldersStream().first;

      expect(folders, hasLength(1));
      expect(folders.single.noteFolderTitle, 'Random');
      // Unchanged from every earlier version: sync and other devices match
      // the default folder on it.
      expect(folders.single.uuid, '0eb42edd-30f1-57f7-846a-c3ff6114ff3e');
      expect(DefaultFolder.uuid, folders.single.uuid);
      expect(await db.select(db.noteFolders).get(), hasLength(1));

      // The default is the one the editor falls back to.
      final fallback = await DriftNoteFolderService.ensureDefaultFolder();
      expect(fallback.id, folders.single.noteFolderId);
      expect(await db.select(db.noteFolders).get(), hasLength(1));
    });

    test('only the default is prepopulated', () {
      expect(DriftNoteFolderService.prepopulatedFolderTitles, ['Random']);
    });
  });

  test('an existing install keeps its five folders untouched', () async {
    const legacy = ['Random', 'HomeWork', 'Workout', 'Office', 'Sports'];
    for (final title in legacy) {
      await insert(title, title == 'Random' ? DefaultFolder.uuid : 'u-$title');
    }
    SharedPreferences.setMockInitialValues({kDidPopulatedNoteFolder: true});

    await DriftNoteFolderService.watchAllNoteFoldersStream().first;
    await DriftNoteFolderService.ensureDefaultFolder();

    final rows = await db.select(db.noteFolders).get();
    expect(rows.map((f) => f.noteFolderTitle), unorderedEquals(legacy));
  });

  group('display name', () {
    const expected = {
      'en': 'Notes',
      'es': 'Notas',
      'pt': 'Notas',
      'it': 'Note',
      'fr': 'Notes',
      'th': 'โน้ต',
      'bn': 'নোট',
      'ar': 'ملاحظات',
      'fa': 'یادداشت‌ها',
    };

    test('the default folder is localized in every supported locale', () {
      for (final locale in LocaleController.supportedLocales) {
        final l10n = lookupAppL10n(locale);
        expect(
          folderDisplayName(l10n, 'Random', DefaultFolder.uuid),
          expected[locale.languageCode],
          reason: locale.toString(),
        );
      }
      expect(expected.keys.toSet(),
          LocaleController.supportedLocales.map((l) => l.languageCode).toSet());
    });

    test('a renamed default shows its stored name', () {
      final es = lookupAppL10n(const Locale('es'));
      expect(folderDisplayName(es, 'Escuela', DefaultFolder.uuid), 'Escuela');
      // Case matters: only the exact stored title is the untouched default.
      expect(folderDisplayName(es, 'random', DefaultFolder.uuid), 'random');
    });

    test('a "Random" without the default uuid shows as stored', () {
      final es = lookupAppL10n(const Locale('es'));
      expect(folderDisplayName(es, 'Random', 'some-v4-uuid'), 'Random');
      expect(folderDisplayName(es, 'Random', null), 'Random');
      expect(folderDisplayName(es, 'Trabajo', 'x'), 'Trabajo');
    });

    test('renaming the default stores the new title and keeps the uuid',
        () async {
      final folder = await DriftNoteFolderService.ensureDefaultFolder();
      await DriftNoteFolderService.renameFolder(folder.id, 'Ideas');

      final row = await db.select(db.noteFolders).getSingle();
      expect(row.noteFolderTitle, 'Ideas');
      expect(row.uuid, DefaultFolder.uuid);
      expect(row.displayName(lookupAppL10n(const Locale('es'))), 'Ideas');
    });

    test('DTOs read from the database carry the uuid the display needs',
        () async {
      final folder = await DriftNoteFolderService.ensureDefaultFolder();
      expect(folder.uuid, DefaultFolder.uuid);
      expect(folder.displayName(lookupAppL10n(const Locale('pt'))), 'Notas');
    });
  });

  group('the default display name counts as taken', () {
    test('while the untouched default exists', () async {
      await DriftNoteFolderService.ensureDefaultFolder();
      expect(
          await DriftNoteFolderService.isTitleTaken('notas',
              defaultDisplayName: 'Notas'),
          isTrue);
      await expectLater(
        DriftNoteFolderService.insertNoteFolder('Notas',
            defaultDisplayName: 'Notas'),
        throwsA(isA<FolderTitleTakenException>()),
      );
      // Without the hint the database alone decides, as before.
      expect(await DriftNoteFolderService.isTitleTaken('Notas'), isFalse);
    });

    test('not once the default has been renamed', () async {
      final folder = await DriftNoteFolderService.ensureDefaultFolder();
      await DriftNoteFolderService.renameFolder(folder.id, 'Ideas');
      expect(
          await DriftNoteFolderService.isTitleTaken('Notas',
              defaultDisplayName: 'Notas'),
          isFalse);
    });

    test('the default itself may be renamed to its display name', () async {
      final folder = await DriftNoteFolderService.ensureDefaultFolder();
      await DriftNoteFolderService.renameFolder(folder.id, 'Notas',
          defaultDisplayName: 'Notas');
      final row = await db.select(db.noteFolders).getSingle();
      expect(row.noteFolderTitle, 'Notas');
    });
  });

  testWidgets('the editor folder chip shows the localized default',
      (tester) async {
    Future<void> pump(Locale locale, List<NoteFolderDto> folders) =>
        tester.pumpWidget(MaterialApp(
          theme: PinpointTheme.light(),
          locale: locale,
          supportedLocales: LocaleController.supportedLocales,
          localizationsDelegates: const [
            AppL10n.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: Scaffold(
            body: EditorFolderChip(
                folders: folders, colors: const {}, onTap: () {}),
          ),
        ));

    final def =
        NoteFolderDto(id: 1, title: 'Random', uuid: DefaultFolder.uuid);
    await pump(const Locale('es'), [def]);
    await tester.pumpAndSettle();
    expect(find.text('Notas'), findsOneWidget);
    expect(find.text('Random'), findsNothing);

    await pump(const Locale('es'),
        [NoteFolderDto(id: 1, title: 'Random', uuid: 'legacy-v4')]);
    await tester.pumpAndSettle();
    expect(find.text('Random'), findsOneWidget);
  });
}
