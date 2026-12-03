import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:pinpoint/database/database.dart';
import 'package:pinpoint/dtos/note_attachment_dto.dart';
import 'package:pinpoint/dtos/note_folder_dto.dart';
import 'package:pinpoint/models/filter_options.dart';
import 'package:pinpoint/models/note_todo_item_with_note.dart';
import 'package:pinpoint/models/note_with_details.dart';
import 'package:pinpoint/service_locators/init_service_locators.dart';
import 'package:pinpoint/services/drift_note_folder_service.dart';
import 'package:pinpoint/services/logger_service.dart';
import 'package:pinpoint/services/notification_service.dart';
import 'package:pinpoint/util/note_utils.dart';
import 'package:drift/drift.dart' as drift;
import 'package:uuid/uuid.dart';
import 'package:pinpoint/sync/sync_manager.dart';
import 'package:pinpoint/services/voice_note_service.dart';
import 'package:pinpoint/services/text_note_service.dart';
import 'package:pinpoint/services/todo_list_note_service.dart';
import 'package:pinpoint/services/reminder_note_service.dart';

class DriftNoteService {
  DriftNoteService._();

  /// Whether any item of checklist [todoListNoteId] contains [query]
  /// (lower-cased), so search finds "Buy Milk" for "milk", not just titles.
  static Future<bool> _todoItemsMatch(
      AppDatabase database, int todoListNoteId, String query) async {
    final items = await (database.select(database.todoItemsV2)
          ..where((t) => t.todoListNoteId.equals(todoListNoteId)))
        .get();
    return items.any((item) => item.content.toLowerCase().contains(query));
  }

  /// Extracts plain text from content that might be in JSON Delta format
  /// Supports both JSON Delta (new) and plain text (old) for backward compatibility
  static String _extractPlainTextFromContent(String? content) {
    if (content == null || content.isEmpty) return '';

    try {
      // Try to parse as JSON Delta format
      final jsonData = jsonDecode(content);
      if (jsonData is List) {
        // Rebuild the text line by line. In a delta, a line's block style
        // (list, checklist) rides on its newline, so list items get a "• "
        // and card previews keep their bullets. Embeds are skipped rather
        // than printed as a map.
        final out = StringBuffer();
        final line = StringBuffer();
        for (final op in jsonData) {
          if (op is! Map) continue;
          final insert = op['insert'];
          if (insert is! String) continue;
          final attrs = op['attributes'];
          final block = attrs is Map ? attrs['block'] : null;
          final parts = insert.split('\n');
          for (var i = 0; i < parts.length; i++) {
            line.write(parts[i]);
            if (i < parts.length - 1) {
              final bulleted = block == 'ul' || block == 'ol' || block == 'cl';
              if (bulleted && line.isNotEmpty) out.write('• ');
              out.writeln(line.toString());
              line.clear();
            }
          }
        }
        out.write(line.toString());
        return out.toString().trimRight();
      }
    } catch (e) {
      // Not JSON, return as plain text (backward compatibility)
      return content;
    }

    // Fallback
    return content;
  }

  static Future<Note?> getSingleNote(int noteId) {
    final database = getIt<AppDatabase>();
    return (database.select(database.notes)..where((x) => x.id.equals(noteId)))
        .getSingleOrNull();
  }

  static Future<NoteWithDetails?> getSingleNoteWithDetails(int noteId) async {
    final note = await getSingleNote(noteId);
    if (note == null) return null;

    final database = getIt<AppDatabase>();

    // Get folders
    final folderLinks = await (database.select(database.noteFolderRelations)
          ..where((x) => x.noteId.equals(noteId)))
        .get();
    final folderIds = folderLinks.map((link) => link.noteFolderId).toList();
    final folders = folderIds.isEmpty
        ? <NoteFolderDto>[]
        : await (database.select(database.noteFolders)
              ..where((x) => x.noteFolderId.isIn(folderIds.cast<int>())))
            .get()
            .then((list) => list
                .map((f) => NoteFolderDto(
                      id: f.noteFolderId,
                      title: f.noteFolderTitle,
                      uuid: f.uuid,
                    ))
                .toList());

    // Get todos
    final todos = await (database.select(database.noteTodoItems)
          ..where((x) => x.noteId.equals(noteId)))
        .get();

    // Get text content if note type is text
    String? textContent;
    if (note.noteType == 'text') {
      final textNote = await (database.select(database.textNotes)
            ..where((x) => x.noteId.equals(noteId)))
          .getSingleOrNull();
      textContent = _extractPlainTextFromContent(textNote?.content);
    }

    // Get attachments (empty for now, add if needed)
    final attachments = <NoteAttachmentDto>[];

    return NoteWithDetails(
      note: note,
      folders: folders,
      attachments: attachments,
      todoItems: todos,
      textContent: textContent,
    );
  }

  static Stream<List<Note>> watchRecentNotes() {
    final database = getIt<AppDatabase>();
    return (database.select(database.notes)
          ..orderBy([
            (x) =>
                OrderingTerm(expression: x.updatedAt, mode: OrderingMode.desc)
          ]))
        .watch();
  }

  /// Temporarily kept for backward compatibility
  /// @deprecated Use type-specific methods instead:
  /// - TextNoteService.upsertTextNote() for text notes
  /// - VoiceNoteService.upsertVoiceNote() for voice notes
  /// - TodoListNoteService.upsertTodoListNote() for todo lists
  /// - ReminderNoteService.upsertReminderNote() for reminders
  /// This method will be removed in a future version.
  /// Currently used by: BackgroundSaveQueueService
  @Deprecated('Use type-specific note services instead')
  static Future<int> upsertANewTitleContentNote(
    NotesCompanion note,
    int? previousNoteId,
  ) async {
    try {
      final database = getIt<AppDatabase>();

      // For now, only save the base note fields
      // Type-specific data needs to be saved separately
      if (previousNoteId != null) {
        final existingNote = await getSingleNote(previousNoteId);
        if (existingNote != null) {
          log.d('Updating existing note...');
          await database.update(database.notes).replace(note.copyWith(
                id: Value(previousNoteId),
                isSynced: Value(false), // Mark as needing upload
                isDeleted: Value(existingNote.isDeleted), // IMPORTANT: Preserve isDeleted flag
                isArchived: Value(existingNote.isArchived), // IMPORTANT: Preserve isArchived flag
                isPinned: Value(existingNote.isPinned), // IMPORTANT: Preserve isPinned flag
              ));
          return existingNote.id;
        }
      }

      log.d('Adding new note...');
      // Generate UUID for new note
      const uuid = Uuid();
      final noteWithUuid = note.copyWith(
        uuid: Value(uuid.v4()),
      );
      // isSynced defaults to false for new notes
      final newNoteId = await database.into(database.notes).insert(noteWithUuid);
      return newNoteId;
    } catch (e, st) {
      log.e('Failed to insert/update note', e, st);
      return 0;
    }
  }

  static Future<bool> upsertNoteAttachments(
      List<NoteAttachmentDto> attachments, int noteId) async {
    try {
      final database = getIt<AppDatabase>();
      if (attachments.isEmpty) return true;

      for (final attachment in attachments) {
        final existingAttachment =
            await (database.select(database.noteAttachments)
                  ..where((tbl) =>
                      tbl.attachmentPath.equals(attachment.path) &
                      tbl.noteId.equals(noteId)))
                .getSingleOrNull();

        final attachmentCompanion = NoteAttachmentsCompanion(
          attachmentName: Value(attachment.name),
          noteId: Value(noteId),
          attachmentMimeType: Value(attachment.mimeType),
          attachmentPath: Value(attachment.path),
        );

        if (existingAttachment != null) {
          log.d('Updating attachment: ${attachment.name}');
          await database.update(database.noteAttachments).replace(
              attachmentCompanion.copyWith(id: Value(existingAttachment.id)));
        } else {
          log.d('Inserting new attachment: ${attachment.name}');
          await database
              .into(database.noteAttachments)
              .insert(attachmentCompanion);
        }
      }
      return true;
    } catch (e, st) {
      log.e('Failed to upsert note attachments', e, st);
      return false;
    }
  }

  static Stream<List<NoteAttachment>> watchNoteAttachmentsById(int noteId) {
    final database = getIt<AppDatabase>();
    return (database.select(database.noteAttachments)
          ..where((x) => x.noteId.equals(noteId)))
        .watch();
  }

  static Future<NoteTodoItem> insertTodoItem({
    required int noteId,
    required String title,
    int orderIndex = 0,
  }) async {
    final database = getIt<AppDatabase>();

    // Get the note's UUID
    final note = await getSingleNote(noteId);
    if (note == null) {
      throw Exception('Note not found for ID: $noteId');
    }

    // Generate UUID for todo item
    const uuid = Uuid();
    final todoCompanion = NoteTodoItemsCompanion(
      uuid: Value(uuid.v4()),
      noteId: Value(noteId),
      noteUuid: Value(note.uuid),
      todoTitle: Value(title),
      isDone: Value(false),
      orderIndex: Value(orderIndex),
    );
    final id =
        await database.into(database.noteTodoItems).insert(todoCompanion);
    return NoteTodoItem(
        id: id,
        uuid: todoCompanion.uuid.value,
        noteId: noteId,
        noteUuid: note.uuid,
        todoTitle: title,
        isDone: false,
        orderIndex: orderIndex);
  }

  static Future<void> updateTodoItemStatus(int todoId, bool isDone) async {
    final database = getIt<AppDatabase>();
    await (database.update(database.noteTodoItems)
          ..where((tbl) => tbl.id.equals(todoId)))
        .write(NoteTodoItemsCompanion(isDone: Value(isDone)));
  }

  static Future<void> updateTodoItemTitle(int todoId, String newTitle) async {
    final database = getIt<AppDatabase>();
    await (database.update(database.noteTodoItems)
          ..where((tbl) => tbl.id.equals(todoId)))
        .write(NoteTodoItemsCompanion(todoTitle: Value(newTitle)));
  }

  static Future<void> deleteTodoItem(int todoId) async {
    final database = getIt<AppDatabase>();
    await (database.delete(database.noteTodoItems)
          ..where((tbl) => tbl.id.equals(todoId)))
        .go();
  }

  static Future<void> softDeleteNoteById(int noteId) async {
    final database = getIt<AppDatabase>();
    await (database.update(database.notes)
          ..where((tbl) => tbl.id.equals(noteId)))
        .write(NotesCompanion(
      isDeleted: Value(true),
      isSynced: Value(false), // Mark as needing upload
    ));
    NotificationService.cancelNotification(noteId);
    log.i("Note with ID $noteId soft-deleted successfully.");

    // Trigger sync to upload the deletion to cloud
    try {
      final syncManager = getIt<SyncManager>();
      await syncManager.sync();
      log.i("Soft delete synced to cloud for note $noteId");
    } catch (e) {
      log.w("Failed to sync deletion to cloud: $e");
      // Continue anyway - sync will happen on next app launch
    }
  }

  static Future<void> restoreNoteById(int noteId) async {
    final database = getIt<AppDatabase>();
    await (database.update(database.notes)
          ..where((tbl) => tbl.id.equals(noteId)))
        .write(NotesCompanion(
      isDeleted: Value(false),
      isSynced: Value(false), // Mark as needing upload
    ));
    log.i("Note with ID $noteId restored successfully.");

    // Trigger sync to upload the restored note to cloud
    try {
      final syncManager = getIt<SyncManager>();
      await syncManager.sync();
      log.i("Restore synced to cloud for note $noteId");
    } catch (e) {
      log.w("Failed to sync restored note to cloud: $e");
      // Continue anyway - sync will happen on next app launch
    }
  }

  static Future<void> permanentlyDeleteNoteById(int noteId) async {
    final database = getIt<AppDatabase>();
    NotificationService.cancelNotification(noteId);

    // IMPORTANT: Sync the deleted note to cloud BEFORE deleting locally
    // The note should already be marked as isDeleted=true and isSynced=false
    // This ensures the server knows it was deleted
    try {
      final syncManager = getIt<SyncManager>();
      log.i("Syncing deleted note $noteId to cloud before permanent deletion...");
      await syncManager.sync();
      log.i("Delete synced to cloud for note $noteId");
    } catch (e) {
      log.w("Failed to sync deletion to cloud: $e");
      // Continue anyway - user explicitly wants to delete
    }

    // Delete attachments first to maintain referential integrity
    await (database.delete(database.noteAttachments)
          ..where((tbl) => tbl.noteId.equals(noteId)))
        .go();

    // Now delete the note
    await (database.delete(database.notes)
          ..where((tbl) => tbl.id.equals(noteId)))
        .go();
    log.i("Note with ID $noteId and its attachments permanently deleted.");
  }

  /// Restore a soft-deleted V2 note by routing to the appropriate V2 service
  /// This method handles restoration for all V2 note types
  static Future<void> restoreNoteByIdV2(
    int noteId,
    String noteType,
  ) async {
    try {
      log.i("Restoring V2 note $noteId of type $noteType...");

      // Canonical note types are 'text' | 'todo' | 'voice' | 'reminder'.
      // Legacy aliases ('title_content' | 'todo_list' | 'voice_recording' |
      // 'audio') are kept for backward compatibility with older data.
      switch (noteType) {
        case 'voice':
        case 'voice_recording':
        case 'audio':
          await VoiceNoteService.restoreVoiceNote(noteId);
          break;

        case 'text':
        case 'title_content':
          await TextNoteService.restoreTextNote(noteId);
          break;

        case 'todo':
        case 'todo_list':
          await TodoListNoteService.restoreTodoListNote(noteId);
          break;

        case 'reminder':
          await ReminderNoteService.restoreReminderNote(noteId);
          break;

        default:
          throw Exception('Unknown note type: $noteType');
      }

      log.i("V2 note $noteId of type $noteType restored successfully");
    } catch (e, st) {
      log.e("Failed to restore V2 note $noteId: $e");
      log.e("Stack trace: $st");
      rethrow;
    }
  }

  /// Permanently delete a V2 note by routing to the appropriate V2 service
  /// This method handles deletion for all V2 note types
  static Future<void> permanentlyDeleteNoteByIdV2(
    int noteId,
    String noteType,
  ) async {
    try {
      log.i("Permanently deleting V2 note $noteId of type $noteType...");

      // Canonical note types are 'text' | 'todo' | 'voice' | 'reminder'.
      // Legacy aliases ('title_content' | 'todo_list' | 'voice_recording' |
      // 'audio') are kept for backward compatibility with older data.
      switch (noteType) {
        case 'voice':
        case 'voice_recording':
        case 'audio':
          await VoiceNoteService.permanentlyDeleteVoiceNote(noteId);
          break;

        case 'text':
        case 'title_content':
          await TextNoteService.permanentlyDeleteTextNote(noteId);
          break;

        case 'todo':
        case 'todo_list':
          await TodoListNoteService.permanentlyDeleteTodoListNote(noteId);
          break;

        case 'reminder':
          await ReminderNoteService.permanentlyDeleteReminderNote(noteId);
          break;

        default:
          throw Exception('Unknown note type: $noteType');
      }

      log.i("V2 note $noteId of type $noteType permanently deleted successfully");
    } catch (e, st) {
      log.e("Failed to permanently delete V2 note $noteId: $e");
      log.e("Stack trace: $st");
      rethrow;
    }
  }

  static Future<void> toggleArchiveStatus(int noteId, bool isArchived) async {
    final database = getIt<AppDatabase>();
    await (database.update(database.notes)
          ..where((tbl) => tbl.id.equals(noteId)))
        .write(NotesCompanion(isArchived: Value(isArchived)));

    if (isArchived) {
      NotificationService.cancelNotification(noteId);
    } else {
      // Check if this note has a reminder
      final reminderNote = await (database.select(database.reminderNotes)
            ..where((x) => x.noteId.equals(noteId)))
          .getSingleOrNull();

      if (reminderNote != null &&
          reminderNote.reminderTime.isAfter(DateTime.now())) {
        final note = await getSingleNote(noteId);
        NotificationService.scheduleNotification(
          id: noteId,
          title: note?.noteTitle ?? 'Reminder',
          body: 'Time for your note!',
          scheduledDate: reminderNote.reminderTime,
        );
      }
    }
  }

  static Future<void> togglePinStatus(int noteId, bool isPinned) async {
    final database = getIt<AppDatabase>();
    await (database.update(database.notes)
          ..where((tbl) => tbl.id.equals(noteId)))
        .write(NotesCompanion(isPinned: Value(isPinned)));
  }

  /// Set pinned state on a note, addressing the correct V2 table by id + type.
  static Future<void> setNotePinned(
      int noteId, String noteTypeKey, bool isPinned) async {
    final database = getIt<AppDatabase>();
    final now = DateTime.now();
    switch (noteTypeKey) {
      case 'text':
        await (database.update(database.textNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(TextNotesV2Companion(
                isPinned: Value(isPinned),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'todo':
        await (database.update(database.todoListNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(TodoListNotesV2Companion(
                isPinned: Value(isPinned),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'voice':
        await (database.update(database.voiceNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(VoiceNotesV2Companion(
                isPinned: Value(isPinned),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'reminder':
        await (database.update(database.reminderNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(ReminderNotesV2Companion(
                isPinned: Value(isPinned),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
    }
  }

  /// Set archived state on a note, addressing the correct V2 table by id + type.
  static Future<void> setNoteArchived(
      int noteId, String noteTypeKey, bool isArchived) async {
    final database = getIt<AppDatabase>();
    final now = DateTime.now();
    switch (noteTypeKey) {
      case 'text':
        await (database.update(database.textNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(TextNotesV2Companion(
                isArchived: Value(isArchived),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'todo':
        await (database.update(database.todoListNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(TodoListNotesV2Companion(
                isArchived: Value(isArchived),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'voice':
        await (database.update(database.voiceNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(VoiceNotesV2Companion(
                isArchived: Value(isArchived),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'reminder':
        await (database.update(database.reminderNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(ReminderNotesV2Companion(
                isArchived: Value(isArchived),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
    }
  }

  /// Set the Keep-style color swatch name on a note, addressing the correct V2
  /// table by its id + type key ('text' | 'todo' | 'voice' | 'reminder').
  /// Pass null/'default' to clear the color. Marks the note unsynced.
  static Future<void> setNoteColor(
      int noteId, String noteTypeKey, String? color) async {
    final database = getIt<AppDatabase>();
    final now = DateTime.now();
    final value = (color == null || color == 'default') ? null : color;
    switch (noteTypeKey) {
      case 'text':
        await (database.update(database.textNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(TextNotesV2Companion(
                color: Value(value),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'todo':
        await (database.update(database.todoListNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(TodoListNotesV2Companion(
                color: Value(value),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'voice':
        await (database.update(database.voiceNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(VoiceNotesV2Companion(
                color: Value(value),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
      case 'reminder':
        await (database.update(database.reminderNotesV2)
              ..where((t) => t.id.equals(noteId)))
            .write(ReminderNotesV2Companion(
                color: Value(value),
                updatedAt: Value(now),
                isSynced: const Value(false)));
        break;
    }
  }

  static Future<void> removeReminder(int noteId) async {
    final database = getIt<AppDatabase>();
    // Delete the reminder note data from ReminderNotes table
    await (database.delete(database.reminderNotes)
          ..where((tbl) => tbl.noteId.equals(noteId)))
        .go();
    NotificationService.cancelNotification(noteId);
  }

  static Stream<List<NoteWithDetails>> watchArchivedNotes({
    String searchQuery = '',
    FilterOptions? filterOptions,
  }) {
    try {
      final database = getIt<AppDatabase>();
      final filters = filterOptions ?? FilterOptions.empty;
      log.d(
          '[watchArchivedNotes] start; query="$searchQuery", filters: $filters');

      String whereClause =
          'WHERE n.is_archived = 1 AND n.is_deleted = 0 AND n.note_type != \'todo\'';
      List<dynamic> variables = [];

      // Search in title, content, todo items, folder names, and attachment names (case-insensitive)
      if (searchQuery.isNotEmpty) {
        whereClause += ' AND (n.note_title LIKE ? COLLATE NOCASE'
            ' OR tn.content LIKE ? COLLATE NOCASE'
            ' OR EXISTS (SELECT 1 FROM note_todo_items t WHERE t.note_id = n.id AND t.todo_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_folder_relations r INNER JOIN note_folders f ON r.note_folder_id = f.note_folder_id WHERE r.note_id = n.id AND f.note_folder_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_attachments a WHERE a.note_id = n.id AND a.attachment_name LIKE ? COLLATE NOCASE))';
        final searchPattern = '%$searchQuery%';
        variables = [
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern
        ];
      }

      // Filter by folder IDs
      if (filters.folderIds.isNotEmpty) {
        final placeholders =
            List.filled(filters.folderIds.length, '?').join(',');
        whereClause +=
            ' AND EXISTS (SELECT 1 FROM note_folder_relations r WHERE r.note_id = n.id AND r.note_folder_id IN ($placeholders))';
        variables.addAll(filters.folderIds);
      }

      // Filter by note types
      if (filters.noteTypes.isNotEmpty) {
        final placeholders =
            List.filled(filters.noteTypes.length, '?').join(',');
        whereClause += ' AND n.note_type IN ($placeholders)';
        variables.addAll(filters.noteTypes);
      }

      // Filter by date range
      if (filters.dateRangeStart != null) {
        whereClause += ' AND n.created_at >= ?';
        variables.add(filters.dateRangeStart!.millisecondsSinceEpoch ~/ 1000);
      }
      if (filters.dateRangeEnd != null) {
        final endDate = filters.dateRangeEnd!.add(const Duration(days: 1));
        whereClause += ' AND n.created_at < ?';
        variables.add(endDate.millisecondsSinceEpoch ~/ 1000);
      }

      // Filter by pins only
      if (filters.pinsOnly) {
        whereClause += ' AND n.is_pinned = 1';
      }

      final sql = '''
    SELECT
      n.*,
      tn.content AS text_content,
      (
        SELECT json_group_array(json_object(
          'id', f.note_folder_id,
          'title', f.note_folder_title
        ))
        FROM note_folders f
        INNER JOIN note_folder_relations r ON f.note_folder_id = r.note_folder_id
        WHERE r.note_id = n.id
      ) AS folders,
      a.attachment_mime_type AS attachment_mime_type,
      a.attachment_path AS attachment_path,
      a.attachment_name AS attachment_name,
      t.id AS todo_id,
      t.uuid AS todo_uuid,
      t.todo_title AS todo_title,
      t.is_done AS todo_is_done,
      t.order_index AS todo_order_index
    FROM notes n
    LEFT JOIN text_notes tn ON n.id = tn.note_id
    LEFT JOIN note_attachments a ON n.id = a.note_id
    LEFT JOIN note_todo_items t ON n.id = t.note_id
    $whereClause
    GROUP BY n.id
    ORDER BY n.is_pinned DESC, n.updated_at DESC
    ''';

      log.d('[watchArchivedNotes] SQL: $sql');
      log.d('[watchArchivedNotes] vars: $variables');

      return database
          .customSelect(
            sql,
            variables: variables.map((e) => Variable(e)).toList(),
            readsFrom: {
              database.notes,
              database.noteFolderRelations,
              database.noteFolders,
              database.noteAttachments,
              database.noteTodoItems,
            },
          )
          .watch()
          .handleError((e, st) {
            log.e('[watchArchivedNotes] stream error', e, st);
          })
          .map((rows) {
            log.d('[watchArchivedNotes] rows: ${rows.length}');
            final notesMap = <int, NoteWithDetails>{};

            for (final row in rows) {
              try {
                final noteId = row.read<int>('id');
                notesMap.putIfAbsent(noteId, () {
                  // Folders
                  final foldersJson = row.read<String?>('folders');
                  final List<NoteFolderDto> folders = foldersJson != null
                      ? (jsonDecode(foldersJson) as List<dynamic>)
                          .map((f) => NoteFolderDto(
                                id: f['id'],
                                title: f['title'],
                              ))
                          .toList()
                      : <NoteFolderDto>[];

                  return NoteWithDetails(
                    note: Note(
                      id: noteId,
                      uuid: row.read<String>('uuid'),
                      noteTitle: row.read<String?>('note_title'),
                      noteType: row.read<String>('note_type'),
                      isPinned: row.read<bool>('is_pinned'),
                      createdAt: row.read<DateTime>('created_at'),
                      updatedAt: row.read<DateTime>('updated_at'),
                      isArchived: row.read<bool?>('is_archived') ?? false,
                      isDeleted: row.read<bool?>('is_deleted') ?? false,
                      isSynced: row.read<bool?>('is_synced') ?? false,
                    ),
                    folders: folders,
                    attachments: [],
                    todoItems: [],
                    textContent: _extractPlainTextFromContent(row.read<String?>('text_content')),
                  );
                });

                // Attachments
                final attachmentName = row.read<String?>('attachment_name');
                if (attachmentName != null) {
                  notesMap[noteId]!.attachments.add(
                        NoteAttachmentDto(
                          mimeType: row.read<String?>('attachment_mime_type'),
                          path: row.read<String>('attachment_path'),
                          name: attachmentName,
                        ),
                      );
                }

                // Todos
                final todoTitle = row.read<String?>('todo_title');
                final todoId = row.read<int?>('todo_id');
                if (todoTitle != null && todoId != null) {
                  notesMap[noteId]!.todoItems.add(
                        NoteTodoItem(
                          id: todoId,
                          uuid: row.read<String>('todo_uuid'),
                          noteId: noteId,
                          noteUuid: row.read<String>('note_uuid'),
                          todoTitle: todoTitle,
                          isDone: row.read<bool>('todo_is_done'),
                          orderIndex: row.read<int?>('todo_order_index') ?? 0,
                        ),
                      );
                }
              } catch (rowErr, st) {
                log.e('[watchArchivedNotes] row parse error', rowErr, st);
              }
            }

            log.d('[watchArchivedNotes] parsed notes: ${notesMap.length}');
            return notesMap.values.toList();
          });
    } catch (e, st) {
      log.e('[watchArchivedNotes] fatal error', e, st);
      rethrow;
    }
  }

  static Stream<List<NoteWithDetails>> watchDeletedNotes({
    String searchQuery = '',
    FilterOptions? filterOptions,
  }) {
    try {
      final database = getIt<AppDatabase>();
      final filters = filterOptions ?? FilterOptions.empty;
      log.d(
          '[watchDeletedNotes] start; query="$searchQuery", filters: $filters');

      String whereClause = 'WHERE n.is_deleted = 1 AND n.note_type != \'todo\'';
      List<dynamic> variables = [];

      // Search in title, content, todo items, folder names, and attachment names (case-insensitive)
      if (searchQuery.isNotEmpty) {
        whereClause += ' AND (n.note_title LIKE ? COLLATE NOCASE'
            ' OR tn.content LIKE ? COLLATE NOCASE'
            ' OR EXISTS (SELECT 1 FROM note_todo_items t WHERE t.note_id = n.id AND t.todo_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_folder_relations r INNER JOIN note_folders f ON r.note_folder_id = f.note_folder_id WHERE r.note_id = n.id AND f.note_folder_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_attachments a WHERE a.note_id = n.id AND a.attachment_name LIKE ? COLLATE NOCASE))';
        final searchPattern = '%$searchQuery%';
        variables = [
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern
        ];
      }

      // Filter by folder IDs
      if (filters.folderIds.isNotEmpty) {
        final placeholders =
            List.filled(filters.folderIds.length, '?').join(',');
        whereClause +=
            ' AND EXISTS (SELECT 1 FROM note_folder_relations r WHERE r.note_id = n.id AND r.note_folder_id IN ($placeholders))';
        variables.addAll(filters.folderIds);
      }

      // Filter by note types
      if (filters.noteTypes.isNotEmpty) {
        final placeholders =
            List.filled(filters.noteTypes.length, '?').join(',');
        whereClause += ' AND n.note_type IN ($placeholders)';
        variables.addAll(filters.noteTypes);
      }

      // Filter by date range
      if (filters.dateRangeStart != null) {
        whereClause += ' AND n.created_at >= ?';
        variables.add(filters.dateRangeStart!.millisecondsSinceEpoch ~/ 1000);
      }
      if (filters.dateRangeEnd != null) {
        final endDate = filters.dateRangeEnd!.add(const Duration(days: 1));
        whereClause += ' AND n.created_at < ?';
        variables.add(endDate.millisecondsSinceEpoch ~/ 1000);
      }

      // Filter by pins only
      if (filters.pinsOnly) {
        whereClause += ' AND n.is_pinned = 1';
      }

      final sql = '''
    SELECT
      n.*,
      tn.content AS text_content,
      (
        SELECT json_group_array(json_object(
          'id', f.note_folder_id,
          'title', f.note_folder_title
        ))
        FROM note_folders f
        INNER JOIN note_folder_relations r ON f.note_folder_id = r.note_folder_id
        WHERE r.note_id = n.id
      ) AS folders,
      a.attachment_mime_type AS attachment_mime_type,
      a.attachment_path AS attachment_path,
      a.attachment_name AS attachment_name,
      t.id AS todo_id,
      t.uuid AS todo_uuid,
      t.todo_title AS todo_title,
      t.is_done AS todo_is_done,
      t.order_index AS todo_order_index
    FROM notes n
    LEFT JOIN text_notes tn ON n.id = tn.note_id
    LEFT JOIN note_attachments a ON n.id = a.note_id
    LEFT JOIN note_todo_items t ON n.id = t.note_id
    $whereClause
    GROUP BY n.id
    ORDER BY n.is_pinned DESC, n.updated_at DESC
    ''';

      log.d('[watchDeletedNotes] SQL: $sql');
      log.d('[watchDeletedNotes] vars: $variables');

      return database
          .customSelect(
            sql,
            variables: variables.map((e) => Variable(e)).toList(),
            readsFrom: {
              database.notes,
              database.noteFolderRelations,
              database.noteFolders,
              database.noteAttachments,
              database.noteTodoItems,
            },
          )
          .watch()
          .handleError((e, st) {
            log.e('[watchDeletedNotes] stream error', e, st);
          })
          .map((rows) {
            log.d('[watchDeletedNotes] rows: ${rows.length}');
            final notesMap = <int, NoteWithDetails>{};

            for (final row in rows) {
              try {
                final noteId = row.read<int>('id');
                notesMap.putIfAbsent(noteId, () {
                  // Folders
                  final foldersJson = row.read<String?>('folders');
                  final List<NoteFolderDto> folders = foldersJson != null
                      ? (jsonDecode(foldersJson) as List<dynamic>)
                          .map((f) => NoteFolderDto(
                                id: f['id'],
                                title: f['title'],
                              ))
                          .toList()
                      : <NoteFolderDto>[];

                  return NoteWithDetails(
                    note: Note(
                      id: noteId,
                      uuid: row.read<String>('uuid'),
                      noteTitle: row.read<String?>('note_title'),
                      noteType: row.read<String>('note_type'),
                      isPinned: row.read<bool>('is_pinned'),
                      createdAt: row.read<DateTime>('created_at'),
                      updatedAt: row.read<DateTime>('updated_at'),
                      isArchived: row.read<bool?>('is_archived') ?? false,
                      isDeleted: row.read<bool?>('is_deleted') ?? false,
                      isSynced: row.read<bool?>('is_synced') ?? false,
                    ),
                    folders: folders,
                    attachments: [],
                    todoItems: [],
                    textContent: _extractPlainTextFromContent(row.read<String?>('text_content')),
                  );
                });

                // Attachments
                final attachmentName = row.read<String?>('attachment_name');
                if (attachmentName != null) {
                  notesMap[noteId]!.attachments.add(
                        NoteAttachmentDto(
                          mimeType: row.read<String?>('attachment_mime_type'),
                          path: row.read<String>('attachment_path'),
                          name: attachmentName,
                        ),
                      );
                }

                // Todos
                final todoTitle = row.read<String?>('todo_title');
                final todoId = row.read<int?>('todo_id');
                if (todoTitle != null && todoId != null) {
                  notesMap[noteId]!.todoItems.add(
                        NoteTodoItem(
                          id: todoId,
                          uuid: row.read<String>('todo_uuid'),
                          noteId: noteId,
                          noteUuid: row.read<String>('note_uuid'),
                          todoTitle: todoTitle,
                          isDone: row.read<bool>('todo_is_done'),
                          orderIndex: row.read<int?>('todo_order_index') ?? 0,
                        ),
                      );
                }
              } catch (rowErr, st) {
                log.e('[watchDeletedNotes] row parse error', rowErr, st);
              }
            }

            log.d('[watchDeletedNotes] parsed notes: ${notesMap.length}');
            return notesMap.values.toList();
          });
    } catch (e, st) {
      log.e('[watchDeletedNotes] fatal error', e, st);
      rethrow;
    }
  }

  static Stream<List<NoteWithDetails>> watchNotesWithDetails({
    String searchQuery = '',
    String sortType = 'updatedAt',
    String sortDirection = 'desc',
    FilterOptions? filterOptions,
  }) {
    try {
      final database = getIt<AppDatabase>();
      final filters = filterOptions ?? FilterOptions.empty;
      log.d(
          '[watchNotesWithDetails] start; query="$searchQuery", sort: $sortType $sortDirection, filters: $filters');

      // Exclude todos AND reminders from the count
      // Reminders are a special feature provided for free and don't count toward the 50-note limit
      String whereClause =
          'WHERE n.is_archived = 0 AND n.is_deleted = 0 AND n.note_type != \'todo\' AND n.note_type != \'reminder\'';
      List<dynamic> variables = [];

      // Search in title, content, todo items, folder names, and attachment names (case-insensitive)
      if (searchQuery.isNotEmpty) {
        whereClause += ' AND (n.note_title LIKE ? COLLATE NOCASE'
            ' OR tn.content LIKE ? COLLATE NOCASE'
            ' OR EXISTS (SELECT 1 FROM note_todo_items t WHERE t.note_id = n.id AND t.todo_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_folder_relations r INNER JOIN note_folders f ON r.note_folder_id = f.note_folder_id WHERE r.note_id = n.id AND f.note_folder_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_attachments a WHERE a.note_id = n.id AND a.attachment_name LIKE ? COLLATE NOCASE))';
        final searchPattern = '%$searchQuery%';
        variables = [
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern
        ];
      }

      // Filter by folder IDs
      if (filters.folderIds.isNotEmpty) {
        final placeholders =
            List.filled(filters.folderIds.length, '?').join(',');
        whereClause +=
            ' AND EXISTS (SELECT 1 FROM note_folder_relations r WHERE r.note_id = n.id AND r.note_folder_id IN ($placeholders))';
        variables.addAll(filters.folderIds);
      }

      // Filter by note types
      if (filters.noteTypes.isNotEmpty) {
        final placeholders =
            List.filled(filters.noteTypes.length, '?').join(',');
        whereClause += ' AND n.note_type IN ($placeholders)';
        variables.addAll(filters.noteTypes);
      }

      // Filter by date range
      if (filters.dateRangeStart != null) {
        whereClause += ' AND n.created_at >= ?';
        variables.add(filters.dateRangeStart!.millisecondsSinceEpoch ~/ 1000);
      }
      if (filters.dateRangeEnd != null) {
        // Add 1 day to include the entire end date
        final endDate = filters.dateRangeEnd!.add(const Duration(days: 1));
        whereClause += ' AND n.created_at < ?';
        variables.add(endDate.millisecondsSinceEpoch ~/ 1000);
      }

      // Filter by pins only
      if (filters.pinsOnly) {
        whereClause += ' AND n.is_pinned = 1';
      }

      String orderBy;
      switch (sortType) {
        case 'createdAt':
          orderBy = 'n.created_at';
          break;
        case 'title':
          orderBy = 'n.note_title';
          break;
        case 'updatedAt':
        default:
          orderBy = 'n.updated_at';
          break;
      }

      final sql = '''
    SELECT
      n.*,
      tn.content AS text_content,
      (
        SELECT json_group_array(json_object(
          'id', f.note_folder_id,
          'title', f.note_folder_title
        ))
        FROM note_folders f
        INNER JOIN note_folder_relations r ON f.note_folder_id = r.note_folder_id
        WHERE r.note_id = n.id
      ) AS folders,
      a.attachment_mime_type AS attachment_mime_type,
      a.attachment_path AS attachment_path,
      a.attachment_name AS attachment_name,
      t.id AS todo_id,
      t.uuid AS todo_uuid,
      t.todo_title AS todo_title,
      t.is_done AS todo_is_done,
      t.order_index AS todo_order_index
    FROM notes n
    LEFT JOIN text_notes tn ON n.id = tn.note_id
    LEFT JOIN note_attachments a ON n.id = a.note_id
    LEFT JOIN note_todo_items t ON n.id = t.note_id
    $whereClause
    GROUP BY n.id
    ORDER BY n.is_pinned DESC, $orderBy ${sortDirection.toUpperCase()}
    ''';

      log.d('[watchNotesWithDetails] SQL: $sql');
      log.d('[watchNotesWithDetails] vars: $variables');

      return database
          .customSelect(
            sql,
            variables: variables.map((e) => Variable(e)).toList(),
            readsFrom: {
              database.notes,
              database.noteFolderRelations,
              database.noteFolders,
              database.noteAttachments,
              database.noteTodoItems,
            },
          )
          .watch()
          .handleError((e, st) {
            log.e('[watchNotesWithDetails] stream error', e, st);
          })
          .map(
            (rows) {
              log.d('[watchNotesWithDetails] rows: ${rows.length}');
              final notesMap = <int, NoteWithDetails>{};

              for (final row in rows) {
                try {
                  final noteId = row.read<int>('id');
                  // Parse only once per note id
                  notesMap.putIfAbsent(() {
                    return noteId;
                  }(), () {
                    // Folders
                    final foldersJson = row.read<String?>('folders');
                    final List<NoteFolderDto> folders = foldersJson != null
                        ? (jsonDecode(foldersJson) as List<dynamic>)
                            .map((f) => NoteFolderDto(
                                  id: f['id'],
                                  title: f['title'],
                                ))
                            .toList()
                        : <NoteFolderDto>[];

                    return NoteWithDetails(
                      note: Note(
                        id: noteId,
                        uuid: row.read<String>('uuid'),
                        noteTitle: row.read<String?>('note_title'),
                        noteType: row.read<String>('note_type'),
                        isPinned: row.read<bool>('is_pinned'),
                        createdAt: row.read<DateTime>('created_at'),
                        updatedAt: row.read<DateTime>('updated_at'),
                        isArchived: row.read<bool?>('is_archived') ?? false,
                        isDeleted: row.read<bool?>('is_deleted') ?? false,
                        isSynced: row.read<bool?>('is_synced') ?? false,
                      ),
                      folders: folders,
                      attachments: [],
                      todoItems: [],
                      textContent: _extractPlainTextFromContent(row.read<String?>('text_content')),
                    );
                  });

                  // Attachments
                  final attachmentName = row.read<String?>('attachment_name');
                  if (attachmentName != null) {
                    notesMap[noteId]!.attachments.add(
                          NoteAttachmentDto(
                            mimeType: row.read<String?>('attachment_mime_type'),
                            path: row.read<String>('attachment_path'),
                            name: attachmentName,
                          ),
                        );
                  }

                  // Todos
                  final todoTitle = row.read<String?>('todo_title');
                  final todoId = row.read<int?>('todo_id');
                  if (todoTitle != null && todoId != null) {
                    notesMap[noteId]!.todoItems.add(
                          NoteTodoItem(
                            id: todoId,
                            uuid: row.read<String>('todo_uuid'),
                            noteId: noteId,
                            noteUuid: row.read<String>('note_uuid'),
                            todoTitle: todoTitle,
                            isDone: row.read<bool>('todo_is_done'),
                            orderIndex: row.read<int?>('todo_order_index') ?? 0,
                          ),
                        );
                  }
                } catch (rowErr, st) {
                  log.e('[watchNotesWithDetails] row parse error', rowErr, st);
                }
              }

              log.d('[watchNotesWithDetails] parsed notes: ${notesMap.length}');
              return notesMap.values.toList();
            },
          );
    } catch (e, st) {
      log.e('[watchNotesWithDetails] fatal error', e, st);
      rethrow;
    }
  }

  static Stream<List<NoteWithDetails>> watchNotesWithDetailsByFolder({
    required int folderId,
    String searchQuery = '',
    FilterOptions? filterOptions,
  }) {
    try {
      final database = getIt<AppDatabase>();
      final filters = filterOptions ?? FilterOptions.empty;
      log.d(
          '[watchNotesWithDetailsByFolder] start; folderId=$folderId, query="$searchQuery", filters: $filters');

      String whereClause =
          'WHERE r.note_folder_id = ? AND n.is_archived = 0 AND n.is_deleted = 0';
      List<dynamic> variables = [folderId];

      // Search in title, content, todo items, folder names, and attachment names (case-insensitive)
      if (searchQuery.isNotEmpty) {
        whereClause += ' AND (n.note_title LIKE ? COLLATE NOCASE'
            ' OR tn.content LIKE ? COLLATE NOCASE'
            ' OR EXISTS (SELECT 1 FROM note_todo_items t WHERE t.note_id = n.id AND t.todo_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_folder_relations r2 INNER JOIN note_folders f2 ON r2.note_folder_id = f2.note_folder_id WHERE r2.note_id = n.id AND f2.note_folder_title LIKE ? COLLATE NOCASE)'
            ' OR EXISTS (SELECT 1 FROM note_attachments a WHERE a.note_id = n.id AND a.attachment_name LIKE ? COLLATE NOCASE))';
        final searchPattern = '%$searchQuery%';
        variables.addAll([
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern,
          searchPattern
        ]);
      }

      // Filter by note types
      if (filters.noteTypes.isNotEmpty) {
        final placeholders =
            List.filled(filters.noteTypes.length, '?').join(',');
        whereClause += ' AND n.note_type IN ($placeholders)';
        variables.addAll(filters.noteTypes);
      }

      // Filter by date range
      if (filters.dateRangeStart != null) {
        whereClause += ' AND n.created_at >= ?';
        variables.add(filters.dateRangeStart!.millisecondsSinceEpoch ~/ 1000);
      }
      if (filters.dateRangeEnd != null) {
        final endDate = filters.dateRangeEnd!.add(const Duration(days: 1));
        whereClause += ' AND n.created_at < ?';
        variables.add(endDate.millisecondsSinceEpoch ~/ 1000);
      }

      // Filter by pins only
      if (filters.pinsOnly) {
        whereClause += ' AND n.is_pinned = 1';
      }

      final sql = '''
        SELECT
          n.*,
          tn.content AS text_content,
          (
            SELECT json_group_array(json_object(
              'id', f.note_folder_id,
              'title', f.note_folder_title
            ))
            FROM note_folders f
            INNER JOIN note_folder_relations r_inner ON f.note_folder_id = r_inner.note_folder_id
            WHERE r_inner.note_id = n.id
          ) AS folders,
          a.attachment_mime_type AS attachment_mime_type,
          a.attachment_path AS attachment_path,
          a.attachment_name AS attachment_name,
          t.id AS todo_id,
          t.todo_title AS todo_title,
          t.is_done AS todo_is_done
        FROM notes n
        INNER JOIN note_folder_relations r ON n.id = r.note_id
        LEFT JOIN text_notes tn ON n.id = tn.note_id
        LEFT JOIN note_attachments a ON n.id = a.note_id
        LEFT JOIN note_todo_items t ON n.id = t.note_id
        $whereClause
        GROUP BY n.id
        ORDER BY n.is_pinned DESC, n.updated_at DESC
      ''';

      log.d('[watchNotesWithDetailsByFolder] SQL: $sql');
      log.d('[watchNotesWithDetailsByFolder] vars: $variables');

      return database
          .customSelect(
            sql,
            variables: variables.map((e) => Variable(e)).toList(),
            readsFrom: {
              database.notes,
              database.noteFolderRelations,
              database.noteFolders,
              database.noteAttachments,
              database.noteTodoItems,
            },
          )
          .watch()
          .handleError((e, st) {
            log.e('[watchNotesWithDetailsByFolder] stream error', e, st);
          })
          .map((rows) {
            log.d(
                '[watchNotesWithDetailsByFolder] rows: ${rows.length} for folderId=$folderId');
            final notesMap = <int, NoteWithDetails>{};

            for (final row in rows) {
              try {
                final noteId = row.read<int>('id');
                notesMap.putIfAbsent(noteId, () {
                  // Folders
                  final foldersJson = row.read<String?>('folders');
                  final List<NoteFolderDto> folders = foldersJson != null
                      ? (jsonDecode(foldersJson) as List<dynamic>)
                          .map((f) => NoteFolderDto(
                                id: f['id'],
                                title: f['title'],
                              ))
                          .toList()
                      : <NoteFolderDto>[];

                  return NoteWithDetails(
                    note: Note(
                      id: noteId,
                      uuid: row.read<String>('uuid'),
                      noteTitle: row.read<String?>('note_title'),
                      noteType: row.read<String>('note_type'),
                      isPinned: row.read<bool>('is_pinned'),
                      createdAt: row.read<DateTime>('created_at'),
                      updatedAt: row.read<DateTime>('updated_at'),
                      isArchived: row.read<bool?>('is_archived') ?? false,
                      isDeleted: row.read<bool?>('is_deleted') ?? false,
                      isSynced: row.read<bool?>('is_synced') ?? false,
                    ),
                    folders: folders,
                    attachments: [],
                    todoItems: [],
                    textContent: _extractPlainTextFromContent(row.read<String?>('text_content')),
                  );
                });

                // Attachments
                final attachmentName = row.read<String?>('attachment_name');
                if (attachmentName != null) {
                  notesMap[noteId]!.attachments.add(
                        NoteAttachmentDto(
                          mimeType: row.read<String?>('attachment_mime_type'),
                          path: row.read<String>('attachment_path'),
                          name: attachmentName,
                        ),
                      );
                }

                // Todos
                final todoTitle = row.read<String?>('todo_title');
                final todoId = row.read<int?>('todo_id');
                if (todoTitle != null && todoId != null) {
                  notesMap[noteId]!.todoItems.add(
                        NoteTodoItem(
                          id: todoId,
                          uuid: row.read<String>('todo_uuid'),
                          noteId: noteId,
                          noteUuid: row.read<String>('note_uuid'),
                          todoTitle: todoTitle,
                          isDone: row.read<bool>('todo_is_done'),
                          orderIndex: row.read<int?>('todo_order_index') ?? 0,
                        ),
                      );
                }
              } catch (rowErr, st) {
                log.e('[watchNotesWithDetailsByFolder] row parse error', rowErr,
                    st);
              }
            }

            log.d(
                '[watchNotesWithDetailsByFolder] parsed notes: ${notesMap.length}');
            return notesMap.values.toList();
          });
    } catch (e, st) {
      log.e('[watchNotesWithDetailsByFolder] fatal error', e, st);
      rethrow;
    }
  }

  static Stream<List<NoteTodoItemWithNote>> watchAllTodoItems() {
    try {
      final database = getIt<AppDatabase>();
      log.d('[watchAllTodoItems] start');

      final sql = '''
        SELECT
          t.id AS todo_id,
          t.uuid AS todo_uuid,
          t.note_id AS todo_note_id,
          t.todo_title AS todo_title,
          t.is_done AS todo_is_done,
          t.order_index AS todo_order_index,
          n.uuid AS note_uuid,
          n.note_title AS note_title,
          tn.content AS note_content,
          n.created_at AS note_created_at,
          n.updated_at AS note_updated_at,
          n.note_type AS note_type
        FROM note_todo_items t
        INNER JOIN notes n ON t.note_id = n.id
        LEFT JOIN text_notes tn ON n.id = tn.note_id
        WHERE n.is_archived = 0 AND n.is_deleted = 0
        ORDER BY n.is_pinned DESC, n.updated_at DESC, t.order_index ASC, t.id ASC
      ''';

      log.d('[watchAllTodoItems] SQL: $sql');

      return database
          .customSelect(
            sql,
            readsFrom: {
              database.noteTodoItems,
              database.notes,
              database.textNotes,
            },
          )
          .watch()
          .handleError((e, st) {
            log.e('[watchAllTodoItems] stream error', e, st);
          })
          .map((rows) {
            log.d('[watchAllTodoItems] rows: ${rows.length}');
            return rows.map((row) {
              try {
                final noteTitle = row.read<String?>('note_title');
                final noteContent = row.read<String?>('note_content');

                return NoteTodoItemWithNote(
                  todoItem: NoteTodoItem(
                    id: row.read<int>('todo_id'),
                    uuid: row.read<String>('todo_uuid'),
                    noteId: row.read<int>('todo_note_id'),
                    noteUuid: row.read<String>('note_uuid'),
                    todoTitle: row.read<String>('todo_title'),
                    isDone: row.read<bool>('todo_is_done'),
                    orderIndex: row.read<int>('todo_order_index'),
                  ),
                  noteTitle: getNoteTitleOrPreview(noteTitle, noteContent),
                  noteContent: noteContent,
                  noteCreatedAt: row.read<DateTime>('note_created_at'),
                  noteUpdatedAt: row.read<DateTime>('note_updated_at'),
                  noteType: row.read<String>('note_type'),
                );
              } catch (rowErr, st) {
                log.e('[watchAllTodoItems] row parse error', rowErr, st);
                rethrow;
              }
            }).toList();
          });
    } catch (e, st) {
      log.e('[watchAllTodoItems] fatal error', e, st);
      rethrow;
    }
  }

  static Future<void> importNoteFromJson(String jsonString) async {
    final database = getIt<AppDatabase>();
    final noteJson = jsonDecode(jsonString);

    final title = noteJson['title'] as String;
    final content = noteJson['content'] as String? ?? '';
    final now = DateTime.now();

    // Generate UUID for imported note
    const uuid = Uuid();
    final noteCompanion = NotesCompanion.insert(
      uuid: uuid.v4(),
      noteTitle: drift.Value(title),
      isPinned: drift.Value(false),
      noteType: 'text', // Changed from defaultNoteType to noteType
      createdAt: now,
      updatedAt: now,
    );

    final noteId = await database.into(database.notes).insert(noteCompanion);

    // Insert text content into TextNotes table
    if (content.isNotEmpty) {
      await database.into(database.textNotes).insert(
            TextNotesCompanion(
              noteId: drift.Value(noteId),
              content: drift.Value(content),
            ),
          );
    }

    final folderTitles = noteJson['folders'] as List<dynamic>;
    final folders = <NoteFolderDto>[];
    for (final title in folderTitles) {
      final existingFolder = await (database.select(database.noteFolders)
            ..where((tbl) => tbl.noteFolderTitle.equals(title)))
          .getSingleOrNull();
      if (existingFolder != null) {
        folders.add(NoteFolderDto(
            id: existingFolder.noteFolderId,
            title: existingFolder.noteFolderTitle,
            uuid: existingFolder.uuid));
      } else {
        final newFolderId = await database.into(database.noteFolders).insert(
            NoteFoldersCompanion.insert(
                uuid: uuid.v4(),
                noteFolderTitle: title,
                createdAt: now,
                updatedAt: now));
        folders.add(NoteFolderDto(id: newFolderId, title: title));
      }
    }
    await DriftNoteFolderService.upsertNoteFoldersWithNote(folders, noteId);
  }

  /// Watch all notes from V2 tables (Architecture V8)
  /// Queries text_notes_v2, voice_notes_v2, todo_list_notes_v2, reminder_notes_v2
  /// Converts to NoteWithDetails format for backward compatibility with UI
  /// Watch all todo items from V2 architecture (TodoItemsV2 + TodoListNotesV2)
  /// Returns NoteTodoItemWithNote for compatibility with existing UI
  static Stream<List<NoteTodoItemWithNote>> watchAllTodoItemsV2() {
    try {
      final database = getIt<AppDatabase>();
      log.d('[watchAllTodoItemsV2] start');

      // Join TodoItemsV2 with TodoListNotesV2
      final query = database.select(database.todoItemsV2).join([
        innerJoin(
          database.todoListNotesV2,
          database.todoListNotesV2.id.equalsExp(database.todoItemsV2.todoListNoteId),
        ),
      ])
        ..where(database.todoListNotesV2.isDeleted.equals(false))
        ..orderBy([
          OrderingTerm(expression: database.todoListNotesV2.updatedAt, mode: OrderingMode.desc),
          OrderingTerm(expression: database.todoItemsV2.createdAt, mode: OrderingMode.asc),
        ]);

      return query.watch().map((rows) {
        return rows.map((row) {
          final todoItem = row.readTable(database.todoItemsV2);
          final todoNote = row.readTable(database.todoListNotesV2);

          return NoteTodoItemWithNote(
            todoItem: NoteTodoItem(
              id: todoItem.id,
              uuid: todoItem.uuid,
              noteId: todoNote.id,
              noteUuid: todoNote.uuid,
              todoTitle: todoItem.content,
              isDone: todoItem.isCompleted,
              orderIndex: todoItem.orderIndex,
            ),
            noteTitle: todoNote.title ?? 'Todo List',
            noteType: 'todo',
            noteCreatedAt: todoNote.createdAt,
            noteUpdatedAt: todoNote.updatedAt,
          );
        }).toList();
      });
    } catch (e, st) {
      log.e('[watchAllTodoItemsV2] error: $e');
      log.e('[watchAllTodoItemsV2] stack trace: $st');
      return Stream.value([]);
    }
  }

  /// Emits once immediately, then once per committed write to any table.
  ///
  /// The V2 list streams below used to poll every 100ms — re-running every
  /// query and emitting a fresh list ten times a second, which rebuilt the
  /// whole notes grid continuously even when nothing had changed. Drift
  /// already reports writes (batched per transaction), so recompute on those.
  ///
  /// It listens to all tables rather than a hand-picked list because the
  /// lists also join folders, folder relations and todo items; a missed table
  /// would show stale data, while an extra recompute only costs a query.
  static Stream<void> _databaseChanges(AppDatabase database) async* {
    yield null;
    yield* database.tableUpdates().map((_) {});
  }

  /// Notes of every type that are not in the trash (archived ones count).
  /// One COUNT per table, for the "has this person succeeded yet" gates of
  /// the notification ask and the review prompt.
  static Future<int> countNotes() async {
    final db = getIt<AppDatabase>();
    Future<int> count(TableInfo table, GeneratedColumn<bool> isDeleted) async {
      final n = countAll();
      final row = await (db.selectOnly(table)
            ..addColumns([n])
            ..where(isDeleted.equals(false)))
          .getSingle();
      return row.read(n) ?? 0;
    }

    final counts = await Future.wait([
      count(db.textNotesV2, db.textNotesV2.isDeleted),
      count(db.voiceNotesV2, db.voiceNotesV2.isDeleted),
      count(db.todoListNotesV2, db.todoListNotesV2.isDeleted),
      count(db.reminderNotesV2, db.reminderNotesV2.isDeleted),
    ]);
    return counts.fold<int>(0, (a, b) => a + b);
  }

  static Future<bool> hasAnyNote() async {
    final notes = await watchNotesWithDetailsV2(includeArchived: true).first;
    return notes.isNotEmpty;
  }

  static Stream<List<NoteWithDetails>> watchNotesWithDetailsV2({
    String searchQuery = '',
    String sortType = 'updatedAt',
    String sortDirection = 'desc',
    List<String>? excludeNoteTypes, // Exclude specific note types (e.g., ['todo', 'reminder'])
    bool includeArchived = false, // Filters → "Include archived"
  }) async* {
    final database = getIt<AppDatabase>();

    // Recompute once now, then once per write to the database.
    await for (final _ in _databaseChanges(database)) {
      final textNotes = await database.select(database.textNotesV2).get();
      final voiceNotes = await database.select(database.voiceNotesV2).get();
      final todoNotes = await database.select(database.todoListNotesV2).get();
      final reminderNotes =
          await database.select(database.reminderNotesV2).get();

      List<NoteWithDetails> allNotes = [];

      // Check if note types should be excluded
      final shouldExcludeText = excludeNoteTypes?.contains('text') ?? false;
      final shouldExcludeVoice = excludeNoteTypes?.contains('voice') ?? false;
      final shouldExcludeTodo = excludeNoteTypes?.contains('todo') ?? false;
      final shouldExcludeReminder = excludeNoteTypes?.contains('reminder') ?? false;

      // Convert text notes (skip if excluded)
      if (!shouldExcludeText) {
        for (final textNote in textNotes) {
          if ((textNote.isArchived && !includeArchived) || textNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = textNote.title?.toLowerCase().contains(query) ?? false;
          // The words, not the stored rich-text JSON ("insert" matched every note).
          final matchesContent = _extractPlainTextFromContent(textNote.content)
              .toLowerCase()
              .contains(query);
          if (!matchesTitle && !matchesContent) continue;
        }

        // Get folders for this note
        final folderRelations = await (database.select(database.textNoteFolderRelationsV2)
              ..where((r) => r.textNoteId.equals(textNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Create fake Note object for compatibility
        final fakeNote = Note(
          id: textNote.id,
          uuid: textNote.uuid,
          noteType: 'text',
          noteTitle: textNote.title ?? '',
          isPinned: textNote.isPinned,
          isArchived: textNote.isArchived,
          isDeleted: textNote.isDeleted,
          isSynced: textNote.isSynced,
          createdAt: textNote.createdAt,
          updatedAt: textNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: _extractPlainTextFromContent(textNote.content),
          color: textNote.color,
        ));
        }
      }

      // Convert voice notes (skip if excluded)
      if (!shouldExcludeVoice) {
        for (final voiceNote in voiceNotes) {
          if ((voiceNote.isArchived && !includeArchived) || voiceNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = voiceNote.title?.toLowerCase().contains(query) ?? false;
          final matchesTranscript =
              voiceNote.transcription?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesTranscript) continue;
        }

        // Get folders
        final folderRelations = await (database.select(database.voiceNoteFolderRelationsV2)
              ..where((r) => r.voiceNoteId.equals(voiceNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Generate preview text for voice note
        String? voicePreview;
        if (voiceNote.transcription != null && voiceNote.transcription!.isNotEmpty) {
          // Use transcription if available
          voicePreview = voiceNote.transcription;
        } else if (voiceNote.durationSeconds != null && voiceNote.durationSeconds! > 0) {
          // Show duration
          final duration = Duration(seconds: voiceNote.durationSeconds!);
          final minutes = duration.inMinutes;
          final seconds = duration.inSeconds % 60;
          voicePreview = 'Voice recording ${minutes}m ${seconds}s';
        } else {
          voicePreview = 'Voice recording';
        }

        final fakeNote = Note(
          id: voiceNote.id,
          uuid: voiceNote.uuid,
          noteType: 'voice',
          noteTitle: voiceNote.title ?? 'Voice Note',
          isPinned: voiceNote.isPinned,
          isArchived: voiceNote.isArchived,
          isDeleted: voiceNote.isDeleted,
          isSynced: voiceNote.isSynced,
          createdAt: voiceNote.createdAt,
          updatedAt: voiceNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: voicePreview,
          color: voiceNote.color,
          voiceDurationSeconds: voiceNote.durationSeconds,
        ));
        }
      }

      // Convert todo notes (skip if excluded)
      if (!shouldExcludeTodo) {
        for (final todoNote in todoNotes) {
          if ((todoNote.isArchived && !includeArchived) || todoNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = todoNote.title?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle &&
              !await _todoItemsMatch(database, todoNote.id, query)) {
            continue;
          }
        }

        // Get folders
        final folderRelations = await (database.select(database.todoListNoteFolderRelationsV2)
              ..where((r) => r.todoListNoteId.equals(todoNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Get todo items from TodoItemsV2 table
        final todoItems = await (database.select(database.todoItemsV2)
              ..where((t) => t.todoListNoteId.equals(todoNote.id))
              ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
            .get();

        // Convert TodoItemEntity to NoteTodoItem for compatibility
        final convertedTodoItems = todoItems.map((item) {
          return NoteTodoItem(
            id: item.id,
            uuid: item.uuid,
            noteId: todoNote.id,
            noteUuid: todoNote.uuid,
            todoTitle: item.content,
            isDone: item.isCompleted,
            orderIndex: item.orderIndex,
          );
        }).toList();

        // Generate preview text from todo items
        String? todoPreview;
        if (todoItems.isNotEmpty) {
          final itemsPreview = todoItems.take(3).map((item) {
            final checkbox = item.isCompleted ? '✓' : '○';
            return '$checkbox ${item.content}';
          }).join('\n');
          todoPreview = itemsPreview;
        }

        final fakeNote = Note(
          id: todoNote.id,
          uuid: todoNote.uuid,
          noteType: 'todo',
          noteTitle: todoNote.title ?? 'Todo List',
          isPinned: todoNote.isPinned,
          isArchived: todoNote.isArchived,
          isDeleted: todoNote.isDeleted,
          isSynced: todoNote.isSynced,
          createdAt: todoNote.createdAt,
          updatedAt: todoNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: convertedTodoItems,
          textContent: todoPreview,
          color: todoNote.color,
        ));
        }
      }

      // Convert reminder notes (skip if excluded)
      if (!shouldExcludeReminder) {
        for (final reminderNote in reminderNotes) {
          if ((reminderNote.isArchived && !includeArchived) || reminderNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = reminderNote.title?.toLowerCase().contains(query) ?? false;
          final matchesDesc = reminderNote.description?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesDesc) continue;
        }

        // Get folders
        final folderRelations = await (database.select(database.reminderNoteFolderRelationsV2)
              ..where((r) => r.reminderNoteId.equals(reminderNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        final fakeNote = Note(
          id: reminderNote.id,
          uuid: reminderNote.uuid,
          noteType: 'reminder',
          noteTitle: reminderNote.title ?? 'Reminder',
          isPinned: reminderNote.isPinned,
          isArchived: reminderNote.isArchived,
          isDeleted: reminderNote.isDeleted,
          isSynced: reminderNote.isSynced,
          createdAt: reminderNote.createdAt,
          updatedAt: reminderNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: reminderNote.description,
          color: reminderNote.color,
          reminderAt: reminderNote.reminderTime,
        ));
        }
      }

      // Sort
      allNotes.sort((a, b) {
        final aVal = sortType == 'createdAt' ? a.note.createdAt : a.note.updatedAt;
        final bVal = sortType == 'createdAt' ? b.note.createdAt : b.note.updatedAt;

        if (sortDirection == 'desc') {
          return bVal.compareTo(aVal);
        } else {
          return aVal.compareTo(bVal);
        }
      });

      yield allNotes;
    }
  }

  static Stream<List<NoteWithDetails>> watchArchivedNotesV2({
    String searchQuery = '',
    String sortType = 'updatedAt',
    String sortDirection = 'desc',
    List<String>? excludeNoteTypes, // Exclude specific note types (e.g., ['todo', 'reminder'])
  }) async* {
    final database = getIt<AppDatabase>();

    // Recompute once now, then once per write to the database.
    await for (final _ in _databaseChanges(database)) {
      final textNotes = await database.select(database.textNotesV2).get();
      final voiceNotes = await database.select(database.voiceNotesV2).get();
      final todoNotes = await database.select(database.todoListNotesV2).get();
      final reminderNotes =
          await database.select(database.reminderNotesV2).get();

      List<NoteWithDetails> allNotes = [];

      // Check if note types should be excluded
      final shouldExcludeText = excludeNoteTypes?.contains('text') ?? false;
      final shouldExcludeVoice = excludeNoteTypes?.contains('voice') ?? false;
      final shouldExcludeTodo = excludeNoteTypes?.contains('todo') ?? false;
      final shouldExcludeReminder = excludeNoteTypes?.contains('reminder') ?? false;

      // Convert text notes (skip if excluded)
      if (!shouldExcludeText) {
        for (final textNote in textNotes) {
          if (!textNote.isArchived || textNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = textNote.title?.toLowerCase().contains(query) ?? false;
          // The words, not the stored rich-text JSON ("insert" matched every note).
          final matchesContent = _extractPlainTextFromContent(textNote.content)
              .toLowerCase()
              .contains(query);
          if (!matchesTitle && !matchesContent) continue;
        }

        // Get folders for this note
        final folderRelations = await (database.select(database.textNoteFolderRelationsV2)
              ..where((r) => r.textNoteId.equals(textNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Create fake Note object for compatibility
        final fakeNote = Note(
          id: textNote.id,
          uuid: textNote.uuid,
          noteType: 'text',
          noteTitle: textNote.title ?? '',
          isPinned: textNote.isPinned,
          isArchived: textNote.isArchived,
          isDeleted: textNote.isDeleted,
          isSynced: textNote.isSynced,
          createdAt: textNote.createdAt,
          updatedAt: textNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: _extractPlainTextFromContent(textNote.content),
          color: textNote.color,
        ));
        }
      }

      // Convert voice notes (skip if excluded)
      if (!shouldExcludeVoice) {
        for (final voiceNote in voiceNotes) {
          if (!voiceNote.isArchived || voiceNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = voiceNote.title?.toLowerCase().contains(query) ?? false;
          final matchesTranscript =
              voiceNote.transcription?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesTranscript) continue;
        }

        // Get folders
        final folderRelations = await (database.select(database.voiceNoteFolderRelationsV2)
              ..where((r) => r.voiceNoteId.equals(voiceNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Generate preview text for voice note
        String? voicePreview;
        if (voiceNote.transcription != null && voiceNote.transcription!.isNotEmpty) {
          // Use transcription if available
          voicePreview = voiceNote.transcription;
        } else if (voiceNote.durationSeconds != null && voiceNote.durationSeconds! > 0) {
          // Show duration
          final duration = Duration(seconds: voiceNote.durationSeconds!);
          final minutes = duration.inMinutes;
          final seconds = duration.inSeconds % 60;
          voicePreview = 'Voice recording ${minutes}m ${seconds}s';
        } else {
          voicePreview = 'Voice recording';
        }

        final fakeNote = Note(
          id: voiceNote.id,
          uuid: voiceNote.uuid,
          noteType: 'voice',
          noteTitle: voiceNote.title ?? 'Voice Note',
          isPinned: voiceNote.isPinned,
          isArchived: voiceNote.isArchived,
          isDeleted: voiceNote.isDeleted,
          isSynced: voiceNote.isSynced,
          createdAt: voiceNote.createdAt,
          updatedAt: voiceNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: voicePreview,
          color: voiceNote.color,
          voiceDurationSeconds: voiceNote.durationSeconds,
        ));
        }
      }

      // Convert todo notes (skip if excluded)
      if (!shouldExcludeTodo) {
        for (final todoNote in todoNotes) {
          if (!todoNote.isArchived || todoNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = todoNote.title?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle &&
              !await _todoItemsMatch(database, todoNote.id, query)) {
            continue;
          }
        }

        // Get folders
        final folderRelations = await (database.select(database.todoListNoteFolderRelationsV2)
              ..where((r) => r.todoListNoteId.equals(todoNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Get todo items from TodoItemsV2 table
        final todoItems = await (database.select(database.todoItemsV2)
              ..where((t) => t.todoListNoteId.equals(todoNote.id))
              ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
            .get();

        // Convert TodoItemEntity to NoteTodoItem for compatibility
        final convertedTodoItems = todoItems.map((item) {
          return NoteTodoItem(
            id: item.id,
            uuid: item.uuid,
            noteId: todoNote.id,
            noteUuid: todoNote.uuid,
            todoTitle: item.content,
            isDone: item.isCompleted,
            orderIndex: item.orderIndex,
          );
        }).toList();

        // Generate preview text from todo items
        String? todoPreview;
        if (todoItems.isNotEmpty) {
          final itemsPreview = todoItems.take(3).map((item) {
            final checkbox = item.isCompleted ? '✓' : '○';
            return '$checkbox ${item.content}';
          }).join('\n');
          todoPreview = itemsPreview;
        }

        final fakeNote = Note(
          id: todoNote.id,
          uuid: todoNote.uuid,
          noteType: 'todo',
          noteTitle: todoNote.title ?? 'Todo List',
          isPinned: todoNote.isPinned,
          isArchived: todoNote.isArchived,
          isDeleted: todoNote.isDeleted,
          isSynced: todoNote.isSynced,
          createdAt: todoNote.createdAt,
          updatedAt: todoNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: convertedTodoItems,
          textContent: todoPreview,
          color: todoNote.color,
        ));
        }
      }

      // Convert reminder notes (skip if excluded)
      if (!shouldExcludeReminder) {
        for (final reminderNote in reminderNotes) {
          if (!reminderNote.isArchived || reminderNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = reminderNote.title?.toLowerCase().contains(query) ?? false;
          final matchesDesc = reminderNote.description?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesDesc) continue;
        }

        // Get folders
        final folderRelations = await (database.select(database.reminderNoteFolderRelationsV2)
              ..where((r) => r.reminderNoteId.equals(reminderNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        final fakeNote = Note(
          id: reminderNote.id,
          uuid: reminderNote.uuid,
          noteType: 'reminder',
          noteTitle: reminderNote.title ?? 'Reminder',
          isPinned: reminderNote.isPinned,
          isArchived: reminderNote.isArchived,
          isDeleted: reminderNote.isDeleted,
          isSynced: reminderNote.isSynced,
          createdAt: reminderNote.createdAt,
          updatedAt: reminderNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: reminderNote.description,
          color: reminderNote.color,
          reminderAt: reminderNote.reminderTime,
        ));
        }
      }

      // Sort
      allNotes.sort((a, b) {
        final aVal = sortType == 'createdAt' ? a.note.createdAt : a.note.updatedAt;
        final bVal = sortType == 'createdAt' ? b.note.createdAt : b.note.updatedAt;

        if (sortDirection == 'desc') {
          return bVal.compareTo(aVal);
        } else {
          return aVal.compareTo(bVal);
        }
      });

      yield allNotes;
    }
  }

  static Stream<List<NoteWithDetails>> watchDeletedNotesV2({
    String searchQuery = '',
    String sortType = 'updatedAt',
    String sortDirection = 'desc',
    List<String>? excludeNoteTypes, // Exclude specific note types (e.g., ['todo', 'reminder'])
  }) async* {
    final database = getIt<AppDatabase>();

    // Recompute once now, then once per write to the database.
    await for (final _ in _databaseChanges(database)) {
      final textNotes = await database.select(database.textNotesV2).get();
      final voiceNotes = await database.select(database.voiceNotesV2).get();
      final todoNotes = await database.select(database.todoListNotesV2).get();
      final reminderNotes =
          await database.select(database.reminderNotesV2).get();

      List<NoteWithDetails> allNotes = [];

      // Check if note types should be excluded
      final shouldExcludeText = excludeNoteTypes?.contains('text') ?? false;
      final shouldExcludeVoice = excludeNoteTypes?.contains('voice') ?? false;
      final shouldExcludeTodo = excludeNoteTypes?.contains('todo') ?? false;
      final shouldExcludeReminder = excludeNoteTypes?.contains('reminder') ?? false;

      // Convert text notes (skip if excluded)
      if (!shouldExcludeText) {
        for (final textNote in textNotes) {
          if (!textNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = textNote.title?.toLowerCase().contains(query) ?? false;
          // The words, not the stored rich-text JSON ("insert" matched every note).
          final matchesContent = _extractPlainTextFromContent(textNote.content)
              .toLowerCase()
              .contains(query);
          if (!matchesTitle && !matchesContent) continue;
        }

        // Get folders for this note
        final folderRelations = await (database.select(database.textNoteFolderRelationsV2)
              ..where((r) => r.textNoteId.equals(textNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Create fake Note object for compatibility
        final fakeNote = Note(
          id: textNote.id,
          uuid: textNote.uuid,
          noteType: 'text',
          noteTitle: textNote.title ?? '',
          isPinned: textNote.isPinned,
          isArchived: textNote.isArchived,
          isDeleted: textNote.isDeleted,
          isSynced: textNote.isSynced,
          createdAt: textNote.createdAt,
          updatedAt: textNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: _extractPlainTextFromContent(textNote.content),
          color: textNote.color,
        ));
        }
      }

      // Convert voice notes (skip if excluded)
      if (!shouldExcludeVoice) {
        for (final voiceNote in voiceNotes) {
          if (!voiceNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = voiceNote.title?.toLowerCase().contains(query) ?? false;
          final matchesTranscript =
              voiceNote.transcription?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesTranscript) continue;
        }

        // Get folders
        final folderRelations = await (database.select(database.voiceNoteFolderRelationsV2)
              ..where((r) => r.voiceNoteId.equals(voiceNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Generate preview text for voice note
        String? voicePreview;
        if (voiceNote.transcription != null && voiceNote.transcription!.isNotEmpty) {
          // Use transcription if available
          voicePreview = voiceNote.transcription;
        } else if (voiceNote.durationSeconds != null && voiceNote.durationSeconds! > 0) {
          // Show duration
          final duration = Duration(seconds: voiceNote.durationSeconds!);
          final minutes = duration.inMinutes;
          final seconds = duration.inSeconds % 60;
          voicePreview = 'Voice recording ${minutes}m ${seconds}s';
        } else {
          voicePreview = 'Voice recording';
        }

        final fakeNote = Note(
          id: voiceNote.id,
          uuid: voiceNote.uuid,
          noteType: 'voice',
          noteTitle: voiceNote.title ?? 'Voice Note',
          isPinned: voiceNote.isPinned,
          isArchived: voiceNote.isArchived,
          isDeleted: voiceNote.isDeleted,
          isSynced: voiceNote.isSynced,
          createdAt: voiceNote.createdAt,
          updatedAt: voiceNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: voicePreview,
          color: voiceNote.color,
          voiceDurationSeconds: voiceNote.durationSeconds,
        ));
        }
      }

      // Convert todo notes (skip if excluded)
      if (!shouldExcludeTodo) {
        for (final todoNote in todoNotes) {
          if (!todoNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = todoNote.title?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle &&
              !await _todoItemsMatch(database, todoNote.id, query)) {
            continue;
          }
        }

        // Get folders
        final folderRelations = await (database.select(database.todoListNoteFolderRelationsV2)
              ..where((r) => r.todoListNoteId.equals(todoNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Get todo items from TodoItemsV2 table
        final todoItems = await (database.select(database.todoItemsV2)
              ..where((t) => t.todoListNoteId.equals(todoNote.id))
              ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
            .get();

        // Convert TodoItemEntity to NoteTodoItem for compatibility
        final convertedTodoItems = todoItems.map((item) {
          return NoteTodoItem(
            id: item.id,
            uuid: item.uuid,
            noteId: todoNote.id,
            noteUuid: todoNote.uuid,
            todoTitle: item.content,
            isDone: item.isCompleted,
            orderIndex: item.orderIndex,
          );
        }).toList();

        // Generate preview text from todo items
        String? todoPreview;
        if (todoItems.isNotEmpty) {
          final itemsPreview = todoItems.take(3).map((item) {
            final checkbox = item.isCompleted ? '✓' : '○';
            return '$checkbox ${item.content}';
          }).join('\n');
          todoPreview = itemsPreview;
        }

        final fakeNote = Note(
          id: todoNote.id,
          uuid: todoNote.uuid,
          noteType: 'todo',
          noteTitle: todoNote.title ?? 'Todo List',
          isPinned: todoNote.isPinned,
          isArchived: todoNote.isArchived,
          isDeleted: todoNote.isDeleted,
          isSynced: todoNote.isSynced,
          createdAt: todoNote.createdAt,
          updatedAt: todoNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: convertedTodoItems,
          textContent: todoPreview,
          color: todoNote.color,
        ));
        }
      }

      // Convert reminder notes (skip if excluded)
      if (!shouldExcludeReminder) {
        for (final reminderNote in reminderNotes) {
          if (!reminderNote.isDeleted) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = reminderNote.title?.toLowerCase().contains(query) ?? false;
          final matchesDesc = reminderNote.description?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesDesc) continue;
        }

        // Get folders
        final folderRelations = await (database.select(database.reminderNoteFolderRelationsV2)
              ..where((r) => r.reminderNoteId.equals(reminderNote.id)))
            .get();

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        final fakeNote = Note(
          id: reminderNote.id,
          uuid: reminderNote.uuid,
          noteType: 'reminder',
          noteTitle: reminderNote.title ?? 'Reminder',
          isPinned: reminderNote.isPinned,
          isArchived: reminderNote.isArchived,
          isDeleted: reminderNote.isDeleted,
          isSynced: reminderNote.isSynced,
          createdAt: reminderNote.createdAt,
          updatedAt: reminderNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: reminderNote.description,
          color: reminderNote.color,
          reminderAt: reminderNote.reminderTime,
        ));
        }
      }

      // Sort
      allNotes.sort((a, b) {
        final aVal = sortType == 'createdAt' ? a.note.createdAt : a.note.updatedAt;
        final bVal = sortType == 'createdAt' ? b.note.createdAt : b.note.updatedAt;

        if (sortDirection == 'desc') {
          return bVal.compareTo(aVal);
        } else {
          return aVal.compareTo(bVal);
        }
      });

      yield allNotes;
    }
  }

  static Stream<List<NoteWithDetails>> watchNotesWithDetailsByFolderV2({
    required int folderId,
    String searchQuery = '',
    String sortType = 'updatedAt',
    String sortDirection = 'desc',
    List<String>? excludeNoteTypes, // Exclude specific note types (e.g., ['todo', 'reminder'])
  }) async* {
    final database = getIt<AppDatabase>();

    // Recompute once now, then once per write to the database.
    await for (final _ in _databaseChanges(database)) {
      final textNotes = await database.select(database.textNotesV2).get();
      final voiceNotes = await database.select(database.voiceNotesV2).get();
      final todoNotes = await database.select(database.todoListNotesV2).get();
      final reminderNotes =
          await database.select(database.reminderNotesV2).get();

      List<NoteWithDetails> allNotes = [];

      // Check if note types should be excluded
      final shouldExcludeText = excludeNoteTypes?.contains('text') ?? false;
      final shouldExcludeVoice = excludeNoteTypes?.contains('voice') ?? false;
      final shouldExcludeTodo = excludeNoteTypes?.contains('todo') ?? false;
      final shouldExcludeReminder = excludeNoteTypes?.contains('reminder') ?? false;

      // Convert text notes (skip if excluded)
      if (!shouldExcludeText) {
        for (final textNote in textNotes) {
          if (textNote.isArchived || textNote.isDeleted) continue;

        // Get folders for this note
        final folderRelations = await (database.select(database.textNoteFolderRelationsV2)
              ..where((r) => r.textNoteId.equals(textNote.id)))
            .get();

        // Check if this note belongs to the specified folder
        if (!folderRelations.any((rel) => rel.folderId == folderId)) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = textNote.title?.toLowerCase().contains(query) ?? false;
          // The words, not the stored rich-text JSON ("insert" matched every note).
          final matchesContent = _extractPlainTextFromContent(textNote.content)
              .toLowerCase()
              .contains(query);
          if (!matchesTitle && !matchesContent) continue;
        }

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Create fake Note object for compatibility
        final fakeNote = Note(
          id: textNote.id,
          uuid: textNote.uuid,
          noteType: 'text',
          noteTitle: textNote.title ?? '',
          isPinned: textNote.isPinned,
          isArchived: textNote.isArchived,
          isDeleted: textNote.isDeleted,
          isSynced: textNote.isSynced,
          createdAt: textNote.createdAt,
          updatedAt: textNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: _extractPlainTextFromContent(textNote.content),
          color: textNote.color,
        ));
        }
      }

      // Convert voice notes (skip if excluded)
      if (!shouldExcludeVoice) {
        for (final voiceNote in voiceNotes) {
          if (voiceNote.isArchived || voiceNote.isDeleted) continue;

        // Get folders
        final folderRelations = await (database.select(database.voiceNoteFolderRelationsV2)
              ..where((r) => r.voiceNoteId.equals(voiceNote.id)))
            .get();

        // Check if this note belongs to the specified folder
        if (!folderRelations.any((rel) => rel.folderId == folderId)) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = voiceNote.title?.toLowerCase().contains(query) ?? false;
          final matchesTranscript =
              voiceNote.transcription?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesTranscript) continue;
        }

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Generate preview text for voice note
        String? voicePreview;
        if (voiceNote.transcription != null && voiceNote.transcription!.isNotEmpty) {
          // Use transcription if available
          voicePreview = voiceNote.transcription;
        } else if (voiceNote.durationSeconds != null && voiceNote.durationSeconds! > 0) {
          // Show duration
          final duration = Duration(seconds: voiceNote.durationSeconds!);
          final minutes = duration.inMinutes;
          final seconds = duration.inSeconds % 60;
          voicePreview = 'Voice recording ${minutes}m ${seconds}s';
        } else {
          voicePreview = 'Voice recording';
        }

        final fakeNote = Note(
          id: voiceNote.id,
          uuid: voiceNote.uuid,
          noteType: 'voice',
          noteTitle: voiceNote.title ?? 'Voice Note',
          isPinned: voiceNote.isPinned,
          isArchived: voiceNote.isArchived,
          isDeleted: voiceNote.isDeleted,
          isSynced: voiceNote.isSynced,
          createdAt: voiceNote.createdAt,
          updatedAt: voiceNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: voicePreview,
          color: voiceNote.color,
          voiceDurationSeconds: voiceNote.durationSeconds,
        ));
        }
      }

      // Convert todo notes (skip if excluded)
      if (!shouldExcludeTodo) {
        for (final todoNote in todoNotes) {
          if (todoNote.isArchived || todoNote.isDeleted) continue;

        // Get folders
        final folderRelations = await (database.select(database.todoListNoteFolderRelationsV2)
              ..where((r) => r.todoListNoteId.equals(todoNote.id)))
            .get();

        // Check if this note belongs to the specified folder
        if (!folderRelations.any((rel) => rel.folderId == folderId)) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = todoNote.title?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle &&
              !await _todoItemsMatch(database, todoNote.id, query)) {
            continue;
          }
        }

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        // Get todo items from TodoItemsV2 table
        final todoItems = await (database.select(database.todoItemsV2)
              ..where((t) => t.todoListNoteId.equals(todoNote.id))
              ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]))
            .get();

        // Convert TodoItemEntity to NoteTodoItem for compatibility
        final convertedTodoItems = todoItems.map((item) {
          return NoteTodoItem(
            id: item.id,
            uuid: item.uuid,
            noteId: todoNote.id,
            noteUuid: todoNote.uuid,
            todoTitle: item.content,
            isDone: item.isCompleted,
            orderIndex: item.orderIndex,
          );
        }).toList();

        // Generate preview text from todo items
        String? todoPreview;
        if (todoItems.isNotEmpty) {
          final itemsPreview = todoItems.take(3).map((item) {
            final checkbox = item.isCompleted ? '✓' : '○';
            return '$checkbox ${item.content}';
          }).join('\n');
          todoPreview = itemsPreview;
        }

        final fakeNote = Note(
          id: todoNote.id,
          uuid: todoNote.uuid,
          noteType: 'todo',
          noteTitle: todoNote.title ?? 'Todo List',
          isPinned: todoNote.isPinned,
          isArchived: todoNote.isArchived,
          isDeleted: todoNote.isDeleted,
          isSynced: todoNote.isSynced,
          createdAt: todoNote.createdAt,
          updatedAt: todoNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: convertedTodoItems,
          textContent: todoPreview,
          color: todoNote.color,
        ));
        }
      }

      // Convert reminder notes (skip if excluded)
      if (!shouldExcludeReminder) {
        for (final reminderNote in reminderNotes) {
          if (reminderNote.isArchived || reminderNote.isDeleted) continue;

        // Get folders
        final folderRelations = await (database.select(database.reminderNoteFolderRelationsV2)
              ..where((r) => r.reminderNoteId.equals(reminderNote.id)))
            .get();

        // Check if this note belongs to the specified folder
        if (!folderRelations.any((rel) => rel.folderId == folderId)) continue;

        // Apply search filter
        if (searchQuery.isNotEmpty) {
          final query = searchQuery.toLowerCase();
          final matchesTitle = reminderNote.title?.toLowerCase().contains(query) ?? false;
          final matchesDesc = reminderNote.description?.toLowerCase().contains(query) ?? false;
          if (!matchesTitle && !matchesDesc) continue;
        }

        final folders = <NoteFolderDto>[];
        for (final rel in folderRelations) {
          final folder = await (database.select(database.noteFolders)
                ..where((f) => f.noteFolderId.equals(rel.folderId)))
              .getSingleOrNull();
          if (folder != null) {
            folders.add(NoteFolderDto(
              id: folder.noteFolderId,
              title: folder.noteFolderTitle,
              uuid: folder.uuid,
            ));
          }
        }

        final fakeNote = Note(
          id: reminderNote.id,
          uuid: reminderNote.uuid,
          noteType: 'reminder',
          noteTitle: reminderNote.title ?? 'Reminder',
          isPinned: reminderNote.isPinned,
          isArchived: reminderNote.isArchived,
          isDeleted: reminderNote.isDeleted,
          isSynced: reminderNote.isSynced,
          createdAt: reminderNote.createdAt,
          updatedAt: reminderNote.updatedAt,
        );

        allNotes.add(NoteWithDetails(
          note: fakeNote,
          folders: folders,
          attachments: [],
          todoItems: [],
          textContent: reminderNote.description,
          color: reminderNote.color,
          reminderAt: reminderNote.reminderTime,
        ));
        }
      }

      // Sort
      allNotes.sort((a, b) {
        final aVal = sortType == 'createdAt' ? a.note.createdAt : a.note.updatedAt;
        final bVal = sortType == 'createdAt' ? b.note.createdAt : b.note.updatedAt;

        if (sortDirection == 'desc') {
          return bVal.compareTo(aVal);
        } else {
          return aVal.compareTo(bVal);
        }
      });

      yield allNotes;
    }
  }
}
