import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pinpoint/services/analytics/first_note_event.dart';
import 'package:pinpoint/services/note_saved_moment.dart';
import 'package:go_router/go_router.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:share_plus/share_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:fleather/fleather.dart';
import 'package:file_picker/file_picker.dart';

import '../service_locators/init_service_locators.dart';
import '../services/audio_upload_queue.dart';
import '../services/analytics/analytics_facade.dart';
import '../components/create_note_screen/editor_chrome.dart';
import '../components/create_note_screen/editor_overflow_menu.dart';
import '../components/create_note_screen/note_attachments_section.dart';
import '../components/create_note_screen/note_export_actions.dart';
import '../components/create_note_screen/record_audio_type/voice_fab.dart';
import '../components/create_note_screen/record_audio_type/voice_note_body.dart';
import '../components/create_note_screen/reminder_type/reminder_type_content.dart';
import '../components/create_note_screen/show_note_folder_bottom_sheet.dart';
import '../components/create_note_screen/title_content_type/ocr_scan_card.dart';
import '../components/create_note_screen/todo_list_type/checklist_add_bar.dart';
import '../components/create_note_screen/todo_list_type/checklist_editor.dart';
import '../constants/constants.dart';
import '../database/database.dart';
import '../design_system/design_system.dart';
import '../design_system/components/note_color_picker.dart';
import '../services/drift_note_service.dart';
import '../dtos/note_folder_dto.dart';
import '../navigation/new_note.dart';
import '../screen_arguments/create_note_screen_arguments.dart';
import '../constants/premium_limits.dart';
import '../services/drift_note_folder_service.dart';
import '../services/text_note_service.dart';
import '../services/voice_note_service.dart';
import '../services/voice_recording_files.dart';
import '../services/todo_list_note_service.dart';
import '../services/reminder_note_service.dart';
import '../services/premium_service.dart';
import '../services/ocr_service.dart';
import '../services/note_attachments/note_attachment_service.dart';
import '../sync/held_back_notes.dart';
import '../util/default_folder.dart';
import '../util/folder_palette.dart';
import '../util/show_a_toast.dart';
import '../util/utf16.dart';
import '../widgets/markdown_editor.dart';
import '../widgets/markdown_toolbar.dart';
import '../widgets/premium_gate_dialog.dart';
import '../widgets/usage_stats_bottom_sheet.dart';
import 'package:pinpoint/generated/l10n/app_localizations.dart';

/// CreateNoteScreen V2 - Architecture V8 Implementation
/// Uses new independent note type tables and type-specific services
///
/// Sketchbook layout (SCREENS.md §04/§05): a top bar (back, folder chip, pin,
/// ⋯), a 28/800 title, an "Edited · Encrypted" meta row, then the body for
/// the note type — the rich-text editor with the floating [MarkdownToolbar]
/// and voice button, the checklist with its add bar, the voice recorder, or
/// the reminder form. The pieces live in `lib/components/create_note_screen/`;
/// this State owns the data, saving, recording and quotas.
class CreateNoteScreenV2 extends StatefulWidget {
  static const String kRouteName = '/create-note-v2';
  final CreateNoteScreenArguments? arguments;

  /// When true, the editor is hosted inside a master–detail pane (tablet/iPad)
  /// instead of pushed as a full-screen route. In this mode the exit actions
  /// (back, save & close, delete) invoke [onClose] to clear the pane selection
  /// rather than popping the enclosing page.
  final bool embedded;

  /// Called in place of `Navigator.pop` when [embedded] is true.
  final VoidCallback? onClose;

  const CreateNoteScreenV2({
    super.key,
    this.arguments,
    this.embedded = false,
    this.onClose,
  });

  @override
  State<CreateNoteScreenV2> createState() => _CreateNoteScreenV2State();
}

class _CreateNoteScreenV2State extends State<CreateNoteScreenV2> with WidgetsBindingObserver {
  // Note type selection
  String selectedNoteType = kNoteTypes[0]; // Default to 'Title Content'

  // Common fields
  late TextEditingController _titleController;
  late FocusNode _titleFocusNode;
  List<NoteFolderDto> selectedFolders = [];
  late final Stream<List<NoteFolder>> _foldersStream =
      DriftNoteFolderService.watchFolders();

  // Text note fields
  late FleatherController _fleatherController;
  late FocusNode _textContentFocusNode;
  final ScrollController _pageScrollController = ScrollController();

  /// The uuid of the text or checklist note attachments hang off; null
  /// until the note exists.
  String? _attachmentNoteUuid;

  // OCR: the picked image waiting for "Extract text" (never stored).
  String? _ocrImagePath;
  bool _ocrBusy = false;

  // Voice note fields
  String? _audioFilePath;
  bool _audioTooLargeForCloud = false;
  int? _audioDurationSeconds;
  String? _audioTranscription;
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();
  bool _isRecording = false;
  bool _isPlaying = false;
  // True once a source has been loaded into _audioPlayer. Seeking before a
  // source is set throws "Bad state: No element" inside audioplayers.
  bool _hasAudioSource = false;

  /// True while an opened note's content is still loading from the database.
  /// An existing voice note shows its player meanwhile, not the "tap the mic"
  /// empty state, which used to flash for a moment on every open.
  late bool _loadingExisting = widget.arguments?.existingNote != null;
  Timer? _recordingTimer;
  Duration _recordedDuration = Duration.zero;
  Duration _playbackPosition = Duration.zero;
  Duration _playbackDuration = Duration.zero;

  // Todo list fields
  List<TodoItemEntity> _todoItems = [];
  String? _todoListNoteUuid;
  final FocusNode _addTaskFocusNode = FocusNode();

  // Keep-style note color (swatch name); null = default card color.
  String? _selectedColor;

  // Keep-style note attributes.
  bool _isPinned = false;
  bool _isArchived = false;

  // Reminder fields
  DateTime? _reminderTime;
  late TextEditingController _reminderNotificationTitleController;
  late TextEditingController _reminderNotificationContentController;
  late TextEditingController
      _reminderDescriptionController; // Deprecated, but kept for backward compatibility

  // Recurrence fields
  String _recurrenceType =
      'once'; // once, hourly, daily, weekly, monthly, yearly
  int _recurrenceInterval = 1;
  String _recurrenceEndType = 'never'; // never, after_occurrences, on_date
  String? _recurrenceEndValue;

  // Save tracking
  int? _currentNoteId; // Track saved note ID
  bool _isSaving = false;
  Timer? _autoSaveTimer; // Auto-save timer
  DateTime? _editedAt; // "Edited {date}"

  /// Set once a back press has started saving and leaving, so a second
  /// press while that save runs neither saves again nor pops the screen
  /// underneath.
  bool _leaving = false;

  /// True from [dispose] on. A save started on the way out still finishes
  /// in the database, but must not touch the disposed notifiers.
  bool _disposed = false;

  /// Set when the note is deleted from the ⋯ menu.
  bool _deleted = false;

  /// [_contentSignature] as last loaded or saved. The editor notifies on
  /// every cursor move, and leaving the editor used to save unconditionally,
  /// so merely opening a note re-dated it and jumped it up "Last edited".
  /// Auto-save and the leave paths compare against this instead. Null until
  /// the note exists, so a new note always counts as changed.
  String? _savedSignature;

  /// Everything [_saveNote] writes for the current type. Pin, archive and
  /// colour are left out — they persist the moment they change — and so are
  /// checklist items, which are written row by row as they are edited.
  String _contentSignature() {
    final folders = selectedFolders.map((f) => f.id).toList()..sort();
    final body = switch (selectedNoteType) {
      'Title Content' =>
        MarkdownEditor.controllerToMarkdown(_fleatherController),
      'Record Audio' =>
        '$_audioFilePath|$_audioDurationSeconds|$_audioTranscription',
      'Reminder' => [
          _reminderTime?.toIso8601String(),
          _reminderNotificationTitleController.text,
          _reminderNotificationContentController.text,
          _recurrenceType,
          _recurrenceInterval,
          _recurrenceEndType,
          _recurrenceEndValue,
        ].join('|'),
      _ => '',
    };
    return '${_titleController.text.trim()}\n$folders\n$body';
  }

  bool get _hasUnsavedChanges =>
      _savedSignature == null || _contentSignature() != _savedSignature;

  /// Drives the checklist's "Auto-saved" / "Saving…" chip. Held true for at
  /// least [_savingMinVisible] so a fast local write still reads as a flash.
  final ValueNotifier<bool> _saving = ValueNotifier(false);
  DateTime? _savingSince;
  Timer? _savingOffTimer;
  static const Duration _savingMinVisible = Duration(milliseconds: 600);

  bool get _isText => selectedNoteType == 'Title Content';
  bool get _isTodo => selectedNoteType == 'Todo List';
  bool get _isVoice => selectedNoteType == 'Record Audio';
  bool get _isReminder => selectedNoteType == 'Reminder';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Set initial note type from arguments if provided
    if (widget.arguments?.noticeType != null) {
      selectedNoteType = widget.arguments!.noticeType;
    }

    _titleController = TextEditingController();
    _titleFocusNode = FocusNode();
    _fleatherController = FleatherController();
    _textContentFocusNode = FocusNode();
    _reminderNotificationTitleController = TextEditingController();
    _reminderNotificationContentController = TextEditingController();
    _reminderDescriptionController = TextEditingController(); // Deprecated

    // Add auto-save listeners
    _titleController.addListener(_scheduleAutoSave);
    _fleatherController.addListener(_scheduleAutoSave);
    MarkdownEditor.guardAgainstLoneSurrogates(_fleatherController);
    _reminderNotificationTitleController.addListener(_scheduleAutoSave);
    _reminderNotificationContentController.addListener(_scheduleAutoSave);
    _reminderDescriptionController.addListener(_scheduleAutoSave);

    final sharedText = widget.arguments?.initialText;
    if (sharedText != null) {
      _fleatherController.replaceText(0, 0, withoutLoneSurrogates(sharedText));
    }
    if (widget.arguments?.initialFiles.isNotEmpty ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addAttachments(context, 'shared');
      });
    }

    // Add audio player listeners for playback tracking
    // audioplayers reports a native failure (a file Android cannot open,
    // MEDIA_ERROR_UNKNOWN) as an error on every one of these streams. A
    // listener without onError turns each into an uncaught error, which
    // Crashlytics recorded as a fatal crash (4.4.0, Pixel 7 Pro, Android 17).
    _audioPlayer.onPositionChanged.listen((position) {
      if (mounted) {
        setState(() {
          _playbackPosition = position;
        });
      }
    }, onError: _onPlayerError);

    _audioPlayer.onDurationChanged.listen((duration) {
      if (mounted) {
        setState(() {
          _playbackDuration = duration;
        });
      }
    }, onError: _onPlayerError);

    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _playbackPosition = Duration.zero;
        });
      }
    }, onError: _onPlayerError);

    // Initialize folders
    _initializeFolders();

    // Load existing note if editing
    if (widget.arguments?.existingNote != null) {
      _loadExistingNote();
    } else if (widget.arguments?.autoStartRecording == true && _isVoice) {
      // Opened from the text editor's microphone: record straight away.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startRecording();
      });
    }
  }

  /// Leave the editor: when embedded in a detail pane, clear the selection via
  /// [CreateNoteScreenV2.onClose]; otherwise pop the full-screen route.
  void _exitEditor(BuildContext context) {
    if (widget.embedded) {
      widget.onClose?.call();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  /// Leaving the app (home, switcher, a call, the OS reclaiming it) saves
  /// at once instead of waiting out the autosave debounce: a process killed in
  /// the background gets no further chance (review 2026-11-01, F12).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_autoSaveTimer?.isActive ?? false) {
        _autoSaveTimer?.cancel();
        _autoSaveNote();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSaveTimer?.cancel();
    // The last line of defence: whatever removed this editor (a pop that
    // skipped the back handler, the iOS swipe-back, the tablet pane switching
    // notes, a redirect), unsaved text is written now. [_saveNote] reads the
    // controllers before its first await, so disposing them below cannot lose
    // it. Reminders are saved only by their button, as before.
    //
    // "Editor closed" is signalled after that save, so the after-save prompts
    // see the note it creates (NoteSavedMoment).
    final saveOnClose = !_isReminder && _shouldSave();
    if (saveOnClose) {
      unawaited(_saveNote().catchError((Object e) {
        debugPrint('⚠️ [CreateNoteV2] Saving on close failed: $e');
      }).whenComplete(() {
        if (!widget.embedded) NoteSavedMoment.editorWasClosed();
      }));
    } else if (!widget.embedded) {
      NoteSavedMoment.editorWasClosed();
    }
    _disposed = true;
    _pageScrollController.dispose();
    _savingOffTimer?.cancel();
    _saving.dispose();
    _titleController.dispose();
    _titleFocusNode.dispose();
    _fleatherController.dispose();
    _textContentFocusNode.dispose();
    _addTaskFocusNode.dispose();
    _reminderNotificationTitleController.dispose();
    _reminderNotificationContentController.dispose();
    _reminderDescriptionController.dispose();
    _recordingTimer?.cancel();
    _audioRecorder.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  /// Initialize folders - ensure "Random" folder exists
  Future<void> _initializeFolders() async {
    try {
      // Get existing folders
      final folders =
          await DriftNoteFolderService.watchAllNoteFoldersStream().first;

      // An existing note's own folders win over the default.
      if (folders.isNotEmpty && mounted && selectedFolders.isEmpty) {
        setState(() {
          // Default to first folder (usually "Random")
          selectedFolders = [
            NoteFolderDto(
              id: folders.first.noteFolderId,
              title: folders.first.noteFolderTitle,
              uuid: folders.first.uuid,
            )
          ];
        });
      }
    } catch (e) {
      debugPrint('❌ [CreateNoteV2] Failed to initialize folders: $e');
      // Keep empty folders list if initialization fails
    }
  }

  /// Load existing note for editing
  Future<void> _loadExistingNote() async {
    try {
      final existingNote = widget.arguments!.existingNote!;
      final note = existingNote.note;

      // Set note ID and basic info
      _currentNoteId = note.id;
      _titleController.text = note.noteTitle ?? '';
      _selectedColor = existingNote.color;
      _isPinned = note.isPinned;
      _isArchived = note.isArchived;
      _editedAt = note.updatedAt;

      // Set folders
      selectedFolders = existingNote.folders
          .map((f) => NoteFolderDto(id: f.id, title: f.title, uuid: f.uuid))
          .toList();

      // Load type-specific content based on note type
      if (note.noteType == 'text') {
        // Text note
        selectedNoteType = 'Title Content';
        // Load raw content from database (not the plain text version)
        final textNote = await TextNoteService.getTextNote(note.id);
        _attachmentNoteUuid = textNote?.uuid;
        if (textNote != null && textNote.content.isNotEmpty) {
          _fleatherController.removeListener(_scheduleAutoSave);
          _fleatherController =
              MarkdownEditor.createControllerFromMarkdown(textNote.content);
          _fleatherController.addListener(_scheduleAutoSave);
          MarkdownEditor.guardAgainstLoneSurrogates(_fleatherController);
        }
      } else if (note.noteType == 'voice') {
        // Voice note
        selectedNoteType = 'Record Audio';
        final voiceNote = await VoiceNoteService.getVoiceNote(note.id);
        if (voiceNote != null) {
          _audioFilePath = voiceNote.audioFilePath;
          _audioTooLargeForCloud =
              await AudioUploadQueue.tooLargeForCloud(voiceNote.audioFilePath);
          _audioDurationSeconds = voiceNote.durationSeconds ?? 0;
          _audioTranscription = voiceNote.transcription;
        }
      } else if (note.noteType == 'todo') {
        // Todo note
        selectedNoteType = 'Todo List';
        final todoNote = await TodoListNoteService.getTodoListNote(note.id);
        if (todoNote != null) {
          _todoListNoteUuid = todoNote.uuid;
          _attachmentNoteUuid = todoNote.uuid;
          // Load todo items
          final items = await TodoListNoteService.watchTodoItems(note.id).first;
          _todoItems = items;
        }
      } else if (note.noteType == 'reminder') {
        // Reminder note
        selectedNoteType = 'Reminder';
        final reminderNote = await ReminderNoteService.getReminderNote(note.id);
        if (reminderNote != null) {
          _reminderTime = reminderNote.reminderTime;
          _reminderNotificationTitleController.text =
              reminderNote.notificationTitle ?? reminderNote.title ?? '';
          _reminderNotificationContentController.text =
              reminderNote.notificationContent ?? '';
          _reminderDescriptionController.text = reminderNote.description ??
              ''; // Deprecated, but kept for backward compatibility
          _recurrenceType = reminderNote.recurrenceType;
          _recurrenceInterval = reminderNote.recurrenceInterval;
          _recurrenceEndType = reminderNote.recurrenceEndType;
          _recurrenceEndValue = reminderNote.recurrenceEndValue;
        }
      }

      // Loading set the fields; that is not an edit worth an auto-save.
      _autoSaveTimer?.cancel();
      _savedSignature = _contentSignature();

      if (mounted) {
        setState(() {});
      }

      debugPrint('✅ [CreateNoteV2] Loaded existing note: ${note.id}');
    } catch (e, st) {
      debugPrint('❌ [CreateNoteV2] Failed to load existing note: $e');
      debugPrint('Stack trace: $st');
    } finally {
      if (_loadingExisting) {
        _loadingExisting = false;
        if (mounted) setState(() {});
      }
    }
  }

  /// Show folder selection bottom sheet
  Future<void> _showFolderBottomSheet() async {
    await ShowNoteFolderBottomSheet.show(
      context,
      selected: selectedFolders,
      onChanged: (folders) {
        if (mounted) {
          setState(() {
            selectedFolders = folders;
          });
          // Folder membership is part of the note: save it right away.
          if (_currentNoteId != null && !_isReminder) {
            unawaited(_saveNote().catchError((Object e) {
              debugPrint('⚠️ [CreateNoteV2] Saving folders failed: $e');
            }));
          }
        }
      },
    );
  }

  void _setSaving(bool saving) {
    if (_disposed) return;
    if (saving) {
      _savingOffTimer?.cancel();
      _savingSince = DateTime.now();
      _saving.value = true;
      return;
    }
    final shown = DateTime.now().difference(_savingSince ?? DateTime.now());
    final remaining = _savingMinVisible - shown;
    _savingOffTimer?.cancel();
    if (remaining > Duration.zero) {
      _savingOffTimer = Timer(remaining, () {
        if (mounted && !_disposed) _saving.value = false;
      });
    } else if (mounted) {
      _saving.value = false;
    }
  }

  /// Runs a direct database write (checklist items) under the saving chip.
  Future<T> _withSaving<T>(Future<T> Function() write) async {
    _setSaving(true);
    try {
      final result = await write();
      if (mounted) setState(() => _editedAt = DateTime.now());
      return result;
    } finally {
      _setSaving(false);
    }
  }

  /// Save note based on current type.
  /// [isExplicit] distinguishes user-initiated saves from auto-saves for analytics.
  Future<void> _saveNote({bool isExplicit = false}) async {
    // Read what was typed now, before any await: a save started as the
    // editor closes outlives its controllers. Taken before the writes, so an
    // edit made while they run still counts as unsaved afterwards.
    final signature = _contentSignature();
    final title = _titleController.text.trim();
    final textContent =
        MarkdownEditor.controllerToMarkdown(_fleatherController);

    // Serialize saves: if a save (e.g. the 2-second auto-save) is already
    // running, wait for it to finish instead of bailing out. Bailing out is
    // what made a quick "paste then back" sometimes drop the latest title or
    // body — the explicit back-save would no-op because an auto-save was
    // mid-flight. Waiting guarantees the newest content is persisted.
    while (_isSaving) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    _isSaving = true;
    _setSaving(true);

    try {
      // After the wait: a save that ran meanwhile may have created the note.
      final isNew = _currentNoteId == null;

      // Ensure folders are selected
      if (selectedFolders.isEmpty) {
        await _initializeFolders();
        if (selectedFolders.isEmpty) {
          // No folders at all: never lose the note over it.
          final fallback = await DriftNoteFolderService.ensureDefaultFolder();
          if (mounted) setState(() => selectedFolders = [fallback]);
        }
      }

      int noteId;

      switch (selectedNoteType) {
        case 'Title Content':
          noteId = await _saveTextNote(title, textContent);
          break;

        case 'Record Audio':
          noteId = await _saveVoiceNote(title);
          break;

        case 'Todo List':
          noteId = await _saveTodoListNote(title);
          break;

        case 'Reminder':
          noteId = await _saveReminderNote(title);
          break;

        default:
          throw Exception('Unknown note type: $selectedNoteType');
      }

      _currentNoteId = noteId;
      _savedSignature = signature;

      // Track analytics: always track creates, only track explicit updates
      final analytics = getIt<AnalyticsFacade>();
      final noteTypeKey = _noteTypeToKey(selectedNoteType);

      // Persist the Keep-style note attributes (color, pin, archive).
      await DriftNoteService.setNoteColor(noteId, noteTypeKey, _selectedColor);
      await DriftNoteService.setNotePinned(noteId, noteTypeKey, _isPinned);
      await DriftNoteService.setNoteArchived(noteId, noteTypeKey, _isArchived);
      if (isNew) {
        analytics.trackNoteCreated(noteType: noteTypeKey);
        unawaited(
            FirstNoteEvent.reportIfPending(analytics, noteType: noteTypeKey));
        // The detail pane on wide screens never leaves the shell, so there is
        // no "back home" moment to wait for; only the full-screen editor.
        if (!widget.embedded) NoteSavedMoment.noteCreated();
      } else if (isExplicit) {
        analytics.trackNoteUpdated(noteType: noteTypeKey);
      }

      if (mounted) setState(() => _editedAt = DateTime.now());

      debugPrint('✅ [CreateNoteV2] Note saved successfully: $_currentNoteId');
    } catch (e, st) {
      debugPrint('❌ [CreateNoteV2] Failed to save note: $e');
      debugPrint('Stack trace: $st');
      rethrow;
    } finally {
      // Always release the lock (no setState needed — build doesn't read it).
      _isSaving = false;
      _setSaving(false);
    }
  }

  String _noteTypeToKey(String noteType) {
    switch (noteType) {
      case 'Title Content':
        return 'text';
      case 'Record Audio':
        return 'voice';
      case 'Todo List':
        return 'todo';
      case 'Reminder':
        return 'reminder';
      default:
        return noteType.toLowerCase();
    }
  }

  Future<int> _saveTextNote(String title, String content) async {
    final int noteId;

    if (_currentNoteId != null) {
      // Update existing note
      await TextNoteService.updateTextNote(
        noteId: _currentNoteId!,
        title: title,
        content: content,
        folders: selectedFolders,
      );
      noteId = _currentNoteId!;
    } else {
      // Create new note
      noteId = await TextNoteService.createTextNote(
        title: title,
        content: content,
        folders: selectedFolders,
      );
    }
    return noteId;
  }

  Future<int> _saveVoiceNote(String title) async {
    if (_currentNoteId != null) {
      // Update existing note
      await VoiceNoteService.updateVoiceNote(
        noteId: _currentNoteId!,
        title: title,
        audioFilePath: _audioFilePath,
        folders: selectedFolders,
        durationSeconds: _audioDurationSeconds,
        transcription: _audioTranscription,
      );
      return _currentNoteId!;
    } else {
      // Create new note
      return await VoiceNoteService.createVoiceNote(
        title: title,
        audioFilePath: _audioFilePath ?? '',
        folders: selectedFolders,
        durationSeconds: _audioDurationSeconds,
        transcription: _audioTranscription,
      );
    }
  }

  Future<int> _saveTodoListNote(String title) async {
    if (_currentNoteId != null) {
      // Update existing note
      await TodoListNoteService.updateTodoListNote(
        noteId: _currentNoteId!,
        title: title,
        folders: selectedFolders,
      );
      return _currentNoteId!;
    } else {
      // Create new note with actual todo items (convert to string content)
      final initialItemTexts = _todoItems.map((item) => item.content).toList();
      final noteId = await TodoListNoteService.createTodoListNote(
        title: title,
        folders: selectedFolders,
        initialItems: initialItemTexts.isNotEmpty ? initialItemTexts : null,
      );

      // Get the note UUID for adding items
      final todoNote = await TodoListNoteService.getTodoListNote(noteId);
      if (todoNote != null) {
        _todoListNoteUuid = todoNote.uuid;
      }

      return noteId;
    }
  }

  Future<int> _saveReminderNote(String title) async {
    if (_reminderTime == null) {
      throw Exception('Reminder time is required');
    }

    // Validate that reminder time is in the future
    if (_reminderTime!.isBefore(DateTime.now())) {
      throw Exception('Reminder time must be in the future');
    }

    // Use notification title if provided, otherwise fall back to note title
    final notificationTitle =
        _reminderNotificationTitleController.text.isNotEmpty
            ? _reminderNotificationTitleController.text
            : title;

    if (_currentNoteId != null) {
      // Update existing note
      await ReminderNoteService.updateReminderNote(
        noteId: _currentNoteId!,
        title: title,
        notificationTitle: notificationTitle,
        notificationContent:
            _reminderNotificationContentController.text.isNotEmpty
                ? _reminderNotificationContentController.text
                : null,
        reminderTime: _reminderTime,
        folders: selectedFolders,
        recurrenceType: _recurrenceType,
        recurrenceInterval: _recurrenceInterval,
        recurrenceEndType: _recurrenceEndType,
        recurrenceEndValue: _recurrenceEndValue,
      );
      return _currentNoteId!;
    } else {
      // Create new note(s) - may create multiple for recurring reminders
      final noteIds = await ReminderNoteService.createReminderNote(
        title: title,
        notificationTitle: notificationTitle,
        notificationContent:
            _reminderNotificationContentController.text.isNotEmpty
                ? _reminderNotificationContentController.text
                : null,
        reminderTime: _reminderTime!,
        folders: selectedFolders,
        recurrenceType: _recurrenceType,
        recurrenceInterval: _recurrenceInterval,
        recurrenceEndType: _recurrenceEndType,
        recurrenceEndValue: _recurrenceEndValue,
      );

      // Return the first note ID (parent/primary reminder)
      return noteIds.first;
    }
  }

  /// Schedule auto-save with 2 second debounce
  void _scheduleAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        _autoSaveNote();
      }
    });
  }

  /// Auto-save note based on content
  Future<void> _autoSaveNote() async {
    // No early return while another save runs: [_saveNote] waits its turn,
    // and returning here dropped edits made during that save when the app
    // was backgrounded.
    // Skip auto-save for reminders - they require explicit save due to backend API calls
    // and must have a valid future time
    if (selectedNoteType == 'Reminder') {
      debugPrint(
          '⏭️ [CreateNoteV2] Auto-save skipped: Reminders require explicit save');
      return;
    }

    if (!_shouldSave()) {
      debugPrint('⏭️ [CreateNoteV2] Auto-save skipped: Nothing to save');
      return;
    }

    debugPrint(
        '💾 [CreateNoteV2] Auto-saving note (type: $selectedNoteType)...');

    try {
      await _saveNote();
      debugPrint('✅ [CreateNoteV2] Auto-save completed');
    } catch (e) {
      debugPrint('⚠️ [CreateNoteV2] Auto-save failed: $e');
      // Don't show error to user for auto-save failures
    }
  }

  // ============================================
  // Build
  // ============================================

  @override
  Widget build(BuildContext context) {
    // System back (keyboard open or not), the predictive back gesture and
    // Navigator.maybePop all land here instead of popping the route outright,
    // and save first, like the app-bar arrow. Popping straight away disposed
    // the editor inside the 2-second autosave debounce and dropped what was
    // just typed (4.4.0, A24: type, then BACK twice — keyboard, then editor).
    // The embedded tablet pane is not a route; its dispose saves instead.
    //
    // iOS is the exception: a route that cannot pop loses the edge swipe-back
    // gesture, and iOS has no BACK button for this path to serve. There the
    // pop goes ahead and dispose saves, as it does for any pop that skips
    // [_handleBack].
    return PopScope(
      canPop: widget.embedded || defaultTargetPlatform == TargetPlatform.iOS,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack(context);
      },
      child: _buildEditor(context),
    );
  }

  Widget _buildEditor(BuildContext context) {
    final s = context.sketch;
    // Read above the Scaffold: inside its resizing body the keyboard inset
    // has already been consumed.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final noteColor = NoteSwatch.resolve(_selectedColor)?.color;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    final showVoiceFab = !keyboardOpen &&
        ((_isText) || (_isVoice && (_audioFilePath == null || _isRecording)));

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: s.bg,
      body: DoodleBackground(
        top: _isText ? DoodleBackground.editorTop : DoodleBackground.todoTop,
        squiggle: _isText,
        child: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: SketchContentWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTopBar(),
                    Expanded(
                      child: CustomScrollView(
                        controller: _pageScrollController,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        slivers: [
                          _buildTitleSliver(),
                          ..._buildContentSlivers(),
                        ],
                      ),
                    ),
                    // Keeps the line being typed clear of the floating toolbar.
                    if (_isText && keyboardOpen)
                      const SizedBox(height: EditorToolbar.height + 8),
                    if (_isReminder)
                      SketchBottomCta(
                        button: PillButton(
                          label: AppL10n.of(context).edSaveReminder,
                          onPressed: () => _saveAndClose(context),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Note colour: a 6px pastel strip down the leading edge.
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              child: NoteColorEdge(color: noteColor),
            ),

            if (_isText)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: EditorToolbarDock(
                  keyboardOpen: keyboardOpen,
                  child: MarkdownToolbar(
                    controller: _fleatherController,
                    focusNode: _textContentFocusNode,
                    noteColor: noteColor,
                    onColorPressed: _pickColor,
                    onImagePressed: () => _showAddAttachmentSheet(context),
                  ),
                ),
              ),

            if (_isTodo)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: EditorToolbarDock(
                  keyboardOpen: keyboardOpen,
                  child: ChecklistAddBar(
                    focusNode: _addTaskFocusNode,
                    onAdd: _addTodoItem,
                  ),
                ),
              ),

            if (showVoiceFab)
              PositionedDirectional(
                // The button reserves 10px around its 48px circle for the
                // recording pulse; offset so the circle sits at 104 / 22.
                end: VoiceFab.end - 10,
                bottom: (_isText ? VoiceFab.bottom : 40) - 10 + bottomSafe,
                child: VoiceFab(
                  recording: _isRecording,
                  elapsed: _recordedDuration,
                  semanticLabel: _isText
                      ? AppL10n.of(context).edNewVoiceNote
                      : _isRecording
                          ? AppL10n.of(context).edTapToStop
                          : AppL10n.of(context).edTapToStart,
                  onPressed: _isText
                      ? _openNewVoiceNote
                      : (_isRecording ? _stopRecording : _startRecording),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return EditorTopBar(
      embedded: widget.embedded,
      onBack: () => _handleBack(context),
      folderChip: StreamBuilder<List<NoteFolder>>(
        stream: _foldersStream,
        builder: (context, snapshot) => EditorFolderChip(
          folders: selectedFolders,
          colors: FolderPalette.resolve(snapshot.data ?? const []),
          onTap: _showFolderBottomSheet,
        ),
      ),
      pin: _isText
          ? EditorPinButton(pinned: _isPinned, onPressed: _togglePin)
          : null,
      menu: EditorOverflowMenu(
        entries: _menuEntries,
        onSelected: (value) => _onMenuSelected(context, value),
      ),
    );
  }

  /// Title, meta row and (checklists) the auto-save chip.
  Widget _buildTitleSliver() {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
          SketchSpace.editorX, 26, SketchSpace.editorX, 0),
      sliver: SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EditorTitleField(
              controller: _titleController,
              focusNode: _titleFocusNode,
              onSubmitted: (_) {
                if (_isText) _textContentFocusNode.requestFocus();
                if (_isTodo) _addTaskFocusNode.requestFocus();
              },
            ),
            const SizedBox(height: 2),
            ValueListenableBuilder<Set<String>>(
              valueListenable: HeldBackNotes.notifier,
              builder: (context, heldBack, _) => EditorMetaRow(
                editedAt: _editedAt,
                showEncrypted: _isText || _isTodo,
                localOnly: heldBack.contains(
                    widget.arguments?.existingNote?.note.uuid ?? _attachmentNoteUuid),
              ),
            ),
            if (_isTodo && _currentNoteId != null) ...[
              const SizedBox(height: 4),
              _AutoSaveChip(saving: _saving),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildContentSlivers() {
    switch (selectedNoteType) {
      case 'Title Content':
        return _buildTextNoteContent();
      case 'Record Audio':
        return [_buildVoiceNoteContent()];
      case 'Todo List':
        return [_buildTodoListContent()];
      case 'Reminder':
        return [_buildReminderContent()];
      default:
        return const [SliverToBoxAdapter(child: SizedBox.shrink())];
    }
  }

  List<Widget> _buildTextNoteContent() {
    final l10n = AppL10n.of(context);
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
            SketchSpace.editorX, 10, SketchSpace.editorX, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MarkdownEditor(
                controller: _fleatherController,
                focusNode: _textContentFocusNode,
                scrollController: _pageScrollController,
                hintText: l10n.edBodyHint,
              ),
              if (widget.arguments?.existingNote == null && _currentNoteId == null)
                ListenableBuilder(
                  listenable: Listenable.merge([_fleatherController, _titleController]),
                  builder: (context, _) => _isBlankText()
                      ? _StartAsRow(onPick: _switchNewNoteType)
                      : const SizedBox.shrink(),
                ),
              if (_ocrImagePath != null) ...[
                const SizedBox(height: SketchSpace.section),
                OcrScanCard(
                  imagePath: _ocrImagePath!,
                  busy: _ocrBusy,
                  pillLabel: _ocrPillLabel(l10n),
                  onExtract: _extractOcrText,
                  onDiscard: () => setState(() => _ocrImagePath = null),
                ),
              ],
              if (_attachmentNoteUuid != null)
                NoteAttachmentsSection(
                  noteUuid: _attachmentNoteUuid!,
                  onOpen: _openAttachment,
                  onRemove: _removeAttachment,
                ),
            ],
          ),
        ),
      ),
      // The rest of the page focuses the body, so a short note is still
      // easy to tap into; it also clears the toolbar and voice button.
      SliverFillRemaining(
        hasScrollBody: false,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _focusBodyEnd,
          child: const SizedBox(height: 180),
        ),
      ),
    ];
  }

  bool _isBlankText() =>
      _titleController.text.trim().isEmpty &&
      _fleatherController.document.toPlainText().trim().isEmpty;

  /// A new note that is still blank becomes another type: the one-tap
  /// Create makes text, and this is where the others are discoverable
  /// (review 2026-11-01, F10) without the long-press.
  void _switchNewNoteType(String noticeType) {
    _autoSaveTimer?.cancel();
    context.pushReplacement(
      CreateNoteScreenV2.kRouteName,
      extra: CreateNoteScreenArguments(noticeType: noticeType),
    );
  }

  void _focusBodyEnd() {
    final end = _fleatherController.document.length - 1;
    _fleatherController.updateSelection(
      TextSelection.collapsed(offset: end < 0 ? 0 : end),
    );
    _textContentFocusNode.requestFocus();
  }

  String _ocrPillLabel(AppL10n l10n) {
    if (_ocrBusy) return l10n.edExtracting;
    final premium = PremiumService();
    if (premium.isPremium) return l10n.edExtractText;
    final used = premium.getOcrScansThisMonth();
    const total = PremiumLimits.maxOcrScansPerMonthForFree;
    // Near the limit (the last quarter), show how much is left.
    return used >= total * 0.75
        ? l10n.edExtractTextQuota(used, total)
        : l10n.edExtractText;
  }

  Widget _buildVoiceNoteContent() {
    final premium = PremiumService();
    final cap = premium.getMaxVoiceRecordingDuration();
    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
              SketchSpace.screenX, SketchSpace.section, SketchSpace.screenX, 0),
          sliver: SliverToBoxAdapter(
            child: VoiceNoteBody(
              recording: _isRecording,
              recorded: _recordedDuration,
              hasAudio: _audioFilePath != null || _loadingExisting,
              playing: _isPlaying,
              position: _playbackPosition,
              total: _playbackDuration.inMilliseconds > 0
                  ? _playbackDuration
                  : Duration(
                      seconds: _audioDurationSeconds ??
                          widget.arguments?.existingNote?.voiceDurationSeconds ??
                          0),
              seed: _audioFilePath?.hashCode ?? 0,
              freeCapSeconds: cap > 0 ? cap : null,
              tooLargeToSyncMegabytes: _audioTooLargeForCloud
                  ? AudioUploadQueue.cloudLimitMegabytes
                  : null,
              onRecord: _startRecording,
              onPlay: _startPlayback,
              onPause: _pausePlayback,
              onStop: _stopPlayback,
              onReplace: _replaceRecording,
              onSeek: _seekPlayback,
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 140)),
      ],
    );
  }

  Future<void> _seekPlayback(Duration position) async {
    // Reflect the drag immediately in the UI.
    setState(() {
      _playbackPosition = position;
    });
    // Only seek once a source is loaded; seeking before
    // playback has started throws inside audioplayers.
    if (!_hasAudioSource) return;
    try {
      await _audioPlayer.seek(position);
    } catch (e) {
      debugPrint('❌ [VoiceNote] Failed to seek: $e');
    }
  }

  Widget _buildTodoListContent() {
    return SliverMainAxisGroup(
      slivers: [
        ChecklistEditorSliver(
          items: [
            for (final item in _todoItems)
              ChecklistEntry(
                id: item.id,
                text: item.content,
                done: item.isCompleted,
              ),
          ],
          onToggle: (e) => _toggleTodoItem(e.id),
          onDelete: _deleteTodoItem,
          onReorder: _reorderTodoItems,
          onEdit: _editTodoItem,
        ),
        if (_attachmentNoteUuid != null)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: SketchSpace.editorX),
            sliver: SliverToBoxAdapter(
              child: NoteAttachmentsSection(
                noteUuid: _attachmentNoteUuid!,
                onOpen: _openAttachment,
                onRemove: _removeAttachment,
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(
              height: SketchSpace.dockClearance +
                  MediaQuery.paddingOf(context).bottom),
        ),
      ],
    );
  }

  // ============================================
  // Checklist items
  // ============================================

  Future<void> _reloadTodoItems() async {
    if (_currentNoteId == null) return;
    final items =
        await TodoListNoteService.watchTodoItems(_currentNoteId!).first;
    if (mounted) {
      setState(() {
        _todoItems = items;
      });
    }
  }

  Future<void> _toggleTodoItem(int itemId) async {
    // Move it in this frame; the database follows.
    setState(() {
      _todoItems = [
        for (final i in _todoItems)
          i.id == itemId ? i.copyWith(isCompleted: !i.isCompleted) : i,
      ];
    });
    try {
      await _withSaving(
          () => TodoListNoteService.toggleTodoItemCompletion(itemId));
    } catch (e) {
      debugPrint('❌ Failed to toggle todo item: $e');
    }
    await _reloadTodoItems();
  }

  Future<void> _deleteTodoItem(ChecklistEntry entry) async {
    final index = _todoItems.indexWhere((i) => i.id == entry.id);
    if (index < 0) return;
    final removed = _todoItems[index];
    final previousOrder = [for (final i in _todoItems) i.id];

    // The dismissed row must leave the tree now.
    setState(() {
      _todoItems = List.of(_todoItems)..removeAt(index);
    });

    try {
      await _withSaving(() => TodoListNoteService.deleteTodoItem(entry.id));
    } catch (e) {
      debugPrint('❌ Failed to delete todo item: $e');
      await _reloadTodoItems();
      return;
    }

    if (mounted) {
      final l10n = AppL10n.of(context);
      showSketchToast(
        context: context,
        message: l10n.edTaskDeleted,
        actionLabel: l10n.edUndo,
        onAction: () => _restoreTodoItem(removed, previousOrder),
      );
    }
    await _reloadTodoItems();
  }

  /// Undo for a swiped-away task: re-adds it with its text, state and place.
  Future<void> _restoreTodoItem(
      TodoItemEntity item, List<int> previousOrder) async {
    if (_currentNoteId == null || _todoListNoteUuid == null) return;
    try {
      await _withSaving(() async {
        final newId = await TodoListNoteService.addTodoItem(
          todoListNoteId: _currentNoteId!,
          todoListNoteUuid: _todoListNoteUuid!,
          content: item.content,
          isCompleted: item.isCompleted,
          orderIndex: item.orderIndex,
        );
        final current =
            await TodoListNoteService.watchTodoItems(_currentNoteId!).first;
        final alive = {for (final i in current) i.id};
        final order = [
          for (final id in previousOrder)
            if (id == item.id) newId else if (alive.contains(id)) id,
        ];
        await TodoListNoteService.reorderTodoItems(_currentNoteId!, order);
      });
    } catch (e) {
      debugPrint('❌ Failed to restore todo item: $e');
    }
    await _reloadTodoItems();
  }

  /// [openIds] is the new order of the open tasks; done tasks keep theirs.
  Future<void> _reorderTodoItems(List<int> openIds) async {
    if (_currentNoteId == null) return;
    final byId = {for (final i in _todoItems) i.id: i};
    final order = [
      ...openIds,
      for (final i in _todoItems)
        if (i.isCompleted) i.id,
    ];
    setState(() {
      _todoItems = [
        for (final (index, id) in order.indexed)
          if (byId[id] != null) byId[id]!.copyWith(orderIndex: index),
      ];
    });
    try {
      await _withSaving(
          () => TodoListNoteService.reorderTodoItems(_currentNoteId!, order));
    } catch (e) {
      debugPrint('❌ Failed to reorder todo items: $e');
    }
    await _reloadTodoItems();
  }

  Future<void> _editTodoItem(ChecklistEntry entry, String text) async {
    setState(() {
      _todoItems = [
        for (final i in _todoItems)
          i.id == entry.id ? i.copyWith(content: text) : i,
      ];
    });
    try {
      await _withSaving(() =>
          TodoListNoteService.updateTodoItem(itemId: entry.id, content: text));
    } catch (e) {
      debugPrint('❌ Failed to edit todo item: $e');
    }
    await _reloadTodoItems();
  }

  /// The add bar's Enter / "+". The note is created first if it is new.
  Future<void> _addTodoItem(String content) async {
    // Ensure we have a note created first
    if (_currentNoteId == null) {
      try {
        await _saveNote();
      } catch (e) {
        debugPrint('❌ Failed to create todo list note: $e');
      }
      if (_currentNoteId == null) {
        debugPrint('❌ Failed to create todo list note');
        return;
      }
    }
    await _saveTodoItemToDatabase(content);
  }

  Future<void> _saveTodoItemToDatabase(String content) async {
    try {
      if (_currentNoteId == null || _todoListNoteUuid == null) {
        debugPrint('❌ Cannot add todo item: note not created yet');
        return;
      }

      await _withSaving(() => TodoListNoteService.addTodoItem(
            todoListNoteId: _currentNoteId!,
            todoListNoteUuid: _todoListNoteUuid!,
            content: content,
          ));

      await _reloadTodoItems();
      debugPrint('✅ Added todo item');
    } catch (e) {
      debugPrint('❌ Failed to add todo item: $e');
    }
  }

  Widget _buildReminderContent() {
    return SliverMainAxisGroup(
      slivers: [
        // ReminderTypeContent already returns a SliverToBoxAdapter
        ReminderTypeContent(
          notificationTitleController: _reminderNotificationTitleController,
          notificationContentController: _reminderNotificationContentController,
          selectedDateTime: _reminderTime,
          recurrenceType: _recurrenceType,
          recurrenceInterval: _recurrenceInterval,
          recurrenceEndType: _recurrenceEndType,
          recurrenceEndValue: _recurrenceEndValue,
          onReminderDateTimeChanged: (DateTime selectedDateTime) {
            setState(() {
              _reminderTime = selectedDateTime;
            });
          },
          onRecurrenceTypeChanged: (String type) {
            setState(() {
              _recurrenceType = type;
            });
          },
          onRecurrenceIntervalChanged: (int interval) {
            setState(() {
              _recurrenceInterval = interval;
            });
          },
          onRecurrenceEndTypeChanged: (String type) {
            setState(() {
              _recurrenceEndType = type;
            });
          },
          onRecurrenceEndValueChanged: (String? value) {
            setState(() {
              _recurrenceEndValue = value;
            });
          },
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  // ============================================
  // Top bar actions
  // ============================================

  Future<void> _handleBack(BuildContext context) async {
    if (_leaving) return;
    _leaving = true;
    PinpointHaptics.light();

    // Cancel auto-save timer to prevent conflicts
    _autoSaveTimer?.cancel();

    // Save before exiting (but don't trigger sync to avoid db locks)
    if (_shouldSave()) {
      try {
        await _saveNote();
        // Give a brief moment for save to complete
        await Future.delayed(const Duration(milliseconds: 100));
      } catch (e) {
        debugPrint('⚠️ [CreateNoteV2] Error saving on back: $e');
        // Continue navigation even if save fails
      }
    }

    if (context.mounted) {
      _exitEditor(context);
    } else {
      _leaving = false;
    }
  }

  Future<void> _togglePin() async {
    setState(() => _isPinned = !_isPinned);
    if (_currentNoteId != null) {
      await DriftNoteService.setNotePinned(
        _currentNoteId!,
        _noteTypeToKey(selectedNoteType),
        _isPinned,
      );
    }
  }

  Future<void> _toggleArchive() async {
    setState(() => _isArchived = !_isArchived);
    if (_currentNoteId != null) {
      await DriftNoteService.setNoteArchived(
        _currentNoteId!,
        _noteTypeToKey(selectedNoteType),
        _isArchived,
      );
    }
  }

  Future<void> _pickColor() async {
    PinpointHaptics.light();
    final picked = await showNoteColorPicker(
      context,
      selected: _selectedColor,
    );
    if (picked != null && mounted) {
      setState(() => _selectedColor = picked == 'default' ? null : picked);
      // Persist immediately for already-saved notes.
      if (_currentNoteId != null) {
        await DriftNoteService.setNoteColor(
          _currentNoteId!,
          _noteTypeToKey(selectedNoteType),
          _selectedColor,
        );
      }
    }
  }

  /// The ⋯ menu, rebuilt on each open so the quota counts are current.
  List<EditorMenuEntry> _menuEntries() {
    final l10n = AppL10n.of(context);
    final premium = PremiumService();
    final isPremium = premium.isPremium;
    final exportsUsed = premium.getExportsThisMonth();
    const exportsTotal = PremiumLimits.maxExportsPerMonthForFree;

    return [
      EditorMenuEntry(
          value: 'save', icon: Icons.check_rounded, label: l10n.edSaveAndClose),
      if (!_isText)
        EditorMenuEntry(
          value: 'pin',
          icon: _isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          label: _isPinned ? l10n.edUnpin : l10n.edPin,
        ),
      EditorMenuEntry(
        value: 'archive',
        icon: _isArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
        label: _isArchived ? l10n.edUnarchive : l10n.edArchive,
      ),
      if (_isText || _isTodo)
        EditorMenuEntry(
            value: 'reminder',
            icon: Icons.alarm_add_rounded,
            label: l10n.edMenuReminder),
      EditorMenuEntry(
          value: 'color', icon: Icons.palette_outlined, label: l10n.edColor),
      if (_isText || _isTodo)
        EditorMenuEntry(
            value: 'attach', icon: Icons.attach_file_rounded, label: l10n.attMenuAdd),
      if (_isText) ...[
        EditorMenuEntry(
          value: 'export_pdf',
          icon: Icons.picture_as_pdf_outlined,
          label: isPremium
              ? l10n.edExportPdf
              : l10n.edExportPdfQuota(exportsUsed, exportsTotal),
          dividerBefore: true,
        ),
        EditorMenuEntry(
          value: 'export_markdown',
          icon: Icons.file_download_outlined,
          label: isPremium
              ? l10n.edExportMarkdown
              : l10n.edExportMarkdownQuota(exportsUsed, exportsTotal),
        ),
        EditorMenuEntry(
          value: 'ocr_scan',
          icon: Icons.document_scanner_outlined,
          label: isPremium
              ? l10n.edScanText
              : l10n.edScanTextQuota(premium.getOcrScansThisMonth(),
                  PremiumLimits.maxOcrScansPerMonthForFree),
        ),
      ],
      EditorMenuEntry(
        value: 'share',
        icon: Icons.ios_share_rounded,
        label: l10n.edShare,
        dividerBefore: !_isText,
      ),
      EditorMenuEntry(
          value: 'usage', icon: Icons.analytics_outlined, label: l10n.edUsage),
      if (_currentNoteId != null) ...[
        EditorMenuEntry(
            value: 'info',
            icon: Icons.info_outline_rounded,
            label: l10n.edInfo),
        EditorMenuEntry(
          value: 'delete',
          icon: Icons.delete_outline_rounded,
          label: l10n.commonDelete,
          destructive: true,
          dividerBefore: true,
        ),
      ],
    ];
  }

  Future<void> _onMenuSelected(BuildContext context, String value) async {
    PinpointHaptics.light();
    switch (value) {
      case 'save':
        await _saveAndClose(context);
        break;
      case 'pin':
        await _togglePin();
        break;
      case 'archive':
        await _toggleArchive();
        break;
      case 'reminder':
        _openNewReminder();
        break;
      case 'color':
        await _pickColor();
        break;
      case 'delete':
        _handleDeleteNote(context);
        break;
      case 'share':
        _handleShareNote(context);
        break;
      case 'export_markdown':
        if (!_isText) return;
        await NoteExportActions.exportMarkdown(
          context,
          title: _titleController.text.trim(),
          document: _fleatherController.document,
        );
        break;
      case 'export_pdf':
        if (!_isText) return;
        await NoteExportActions.exportPdf(
          context,
          title: _titleController.text.trim(),
          document: _fleatherController.document,
        );
        break;
      case 'ocr_scan':
        _handleOcrScan(context);
        break;
      case 'attach':
        _showAddAttachmentSheet(context);
        break;
      case 'usage':
        _showUsageStats(context);
        break;
      case 'info':
        _showNoteInfo(context);
        break;
    }
  }

  /// Explicit save, then leave (menu "Save & close", the reminder CTA).
  Future<void> _saveAndClose(BuildContext context) async {
    try {
      await _saveNote(isExplicit: true);
      if (context.mounted) {
        _exitEditor(context);
      }
    } catch (e) {
      if (context.mounted) {
        showSketchToast(
          context: context,
          message: e.toString().replaceAll('Exception: ', ''),
          tone: ToastTone.error,
        );
      }
    }
  }

  /// Opens a new voice note that starts recording (the text editor's mic).
  void _openNewVoiceNote() {
    if (_shouldSave()) {
      _autoSaveTimer?.cancel();
      unawaited(_saveNote().catchError((Object e) {
        debugPrint('⚠️ [CreateNoteV2] Save before voice note failed: $e');
      }));
    }
    context.push(
      CreateNoteScreenV2.kRouteName,
      extra: const CreateNoteScreenArguments(
        noticeType: 'Record Audio',
        autoStartRecording: true,
      ),
    );
  }

  /// Opens the reminder editor on top of this note (the ⋯ menu's "Set a
  /// reminder"), saving first, like the microphone does for a voice note.
  ///
  /// Reminders are their own notes in Pinpoint, so this starts a new one
  /// rather than attaching to this note. Nothing is copied over on purpose:
  /// a reminder's title and text are stored readable on the server so it
  /// can send the push (the reminder editor says so), and this note's text
  /// is end-to-end encrypted. The person types what the reminder should say.
  void _openNewReminder() {
    if (_shouldSave()) {
      _autoSaveTimer?.cancel();
      unawaited(_saveNote().catchError((Object e) {
        debugPrint('⚠️ [CreateNoteV2] Save before reminder failed: $e');
      }));
    }
    context.push(
      CreateNoteScreenV2.kRouteName,
      extra: const CreateNoteScreenArguments(noticeType: NewNote.reminder),
    );
  }

  /// Check if note should be saved
  ///
  /// A new note is created only once it has something in it, so opening the
  /// editor and tapping around never leaves an empty note behind. (Autosave
  /// used to test the body's Delta JSON, which is never empty — an empty
  /// document is `[{"insert":"\n"}]` — and created an empty note two seconds
  /// after the first tap, which then showed "Edited" and a date.) A note that
  /// already exists saves any change, including being emptied; otherwise the
  /// old text would quietly come back.
  bool _shouldSave() {
    if (_deleted || !_hasUnsavedChanges) return false;
    // An opened note whose content has not loaded (or failed to) holds empty
    // fields; writing them would wipe the real note.
    if (widget.arguments?.existingNote != null && _savedSignature == null) {
      return false;
    }
    if (_currentNoteId != null) return true;
    final hasTitle = _titleController.text.trim().isNotEmpty;
    // Check plain text content, not JSON - empty Fleather editor is just "\n"
    final plainText = MarkdownEditor.getPlainText(_fleatherController).trim();
    final hasContent = plainText.isNotEmpty;
    final hasTodos = _todoItems.isNotEmpty;
    final hasReminder = _reminderTime != null;
    final hasAudio = _audioFilePath != null;

    return hasTitle || hasContent || hasTodos || hasReminder || hasAudio;
  }

  // Voice Note Recording Methods

  Future<void> _startRecording() async {
    try {
      // Check and request permission
      if (!await _audioRecorder.hasPermission()) {
        debugPrint('❌ [VoiceNote] No microphone permission');
        return;
      }

      // Not the cache directory, which Android may clear at any time.
      final audioPath = await VoiceRecordingFiles.newRecordingPath();

      // Start recording
      await _audioRecorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 128000,
          sampleRate: 44100,
        ),
        path: audioPath,
      );

      setState(() {
        _isRecording = true;
        _recordedDuration = Duration.zero;
      });

      // Start timer to update duration, stopping free users at the cap.
      _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) return;
        setState(() {
          _recordedDuration =
              Duration(seconds: _recordedDuration.inSeconds + 1);
        });

        // A negative max means unlimited (premium). Free recordings stop at
        // PremiumLimits.maxVoiceRecordingDurationForFree and offer the upgrade
        // — the audio recorded so far is kept, never discarded.
        final maxDuration = PremiumService().getMaxVoiceRecordingDuration();
        if (maxDuration > 0 && _recordedDuration.inSeconds >= maxDuration) {
          unawaited(_stopRecordingAtFreeLimit());
        }
      });

      debugPrint('🎤 [VoiceNote] Started recording to: $audioPath');
    } catch (e) {
      debugPrint('❌ [VoiceNote] Failed to start recording: $e');
    }
  }

  /// Stop because a free user reached the recording cap, then offer Premium.
  ///
  /// The recording is stopped and kept first, so the user never loses what they
  /// just said; the gate is a prompt about the *next* recording, not a
  /// punishment for this one.
  Future<void> _stopRecordingAtFreeLimit() async {
    _recordingTimer?.cancel();
    if (!_isRecording) return;

    await _stopRecording();
    if (!mounted) return;
    await PremiumGateDialog.showVoiceRecordingLimit(context);
  }

  Future<void> _stopRecording() async {
    try {
      final path = await _audioRecorder.stop();
      _recordingTimer?.cancel();

      final tooLarge =
          path != null && await AudioUploadQueue.tooLargeForCloud(path);
      if (path != null && mounted) {
        setState(() {
          _audioFilePath = path;
          _audioTooLargeForCloud = tooLarge;
          _audioDurationSeconds = _recordedDuration.inSeconds;
          _isRecording = false;
        });
        _scheduleAutoSave();
        getIt<AnalyticsFacade>()
            .trackAudioRecorded(durationSeconds: _recordedDuration.inSeconds);
        debugPrint(
            '✅ [VoiceNote] Stopped recording. Duration: $_audioDurationSeconds seconds');
        debugPrint('📁 [VoiceNote] Audio saved to: $path');
      }
    } catch (e) {
      debugPrint('❌ [VoiceNote] Failed to stop recording: $e');
      setState(() {
        _isRecording = false;
      });
    }
  }

  Future<void> _startPlayback() async {
    if (_audioFilePath == null) return;

    try {
      await _audioPlayer.play(DeviceFileSource(_audioFilePath!));
      if (!mounted) return;
      setState(() {
        _isPlaying = true;
        _hasAudioSource = true;
      });
      // Completion is handled by the listener set up in initState.
      debugPrint('▶️ [VoiceNote] Started playback');
    } catch (e) {
      _onPlayerError(e);
    }
  }

  /// A recording that cannot be played: stop showing it as playing, say so
  /// once, and never let it escape as an uncaught error.
  DateTime? _lastPlayerErrorToast;
  void _onPlayerError(Object error) {
    debugPrint('❌ [VoiceNote] Playback failed: $error');
    if (!mounted) return;
    setState(() {
      _isPlaying = false;
      _hasAudioSource = false;
    });
    // The same failure arrives on several streams at once: one toast.
    final now = DateTime.now();
    if (_lastPlayerErrorToast != null &&
        now.difference(_lastPlayerErrorToast!) < const Duration(seconds: 2)) {
      return;
    }
    _lastPlayerErrorToast = now;
    showSketchToast(
      context: context,
      message: AppL10n.of(context).errAudioPlayFailed,
      tone: ToastTone.error,
    );
  }

  Future<void> _pausePlayback() async {
    try {
      await _audioPlayer.pause();
      setState(() {
        _isPlaying = false;
      });
      debugPrint('⏸️ [VoiceNote] Paused playback');
    } catch (e) {
      debugPrint('❌ [VoiceNote] Failed to pause playback: $e');
    }
  }

  Future<void> _stopPlayback() async {
    try {
      await _audioPlayer.stop();
      setState(() {
        _isPlaying = false;
        _playbackPosition = Duration.zero;
      });
      debugPrint('⏹️ [VoiceNote] Stopped playback');
    } catch (e) {
      debugPrint('❌ [VoiceNote] Failed to stop playback: $e');
    }
  }

  Future<void> _replaceRecording() async {
    try {
      // Stop any ongoing playback
      if (_isPlaying) {
        await _stopPlayback();
      }

      // Delete old audio file if it exists
      if (_audioFilePath != null) {
        try {
          final file = File(_audioFilePath!);
          if (await file.exists()) {
            await file.delete();
            debugPrint(
                '🗑️ [VoiceNote] Deleted old audio file: $_audioFilePath');
          }
        } catch (e) {
          debugPrint('⚠️ [VoiceNote] Failed to delete old audio file: $e');
          // Continue anyway - we'll overwrite the path
        }
      }

      // Clear audio state
      setState(() {
        _audioFilePath = null;
        _audioTooLargeForCloud = false;
        _audioDurationSeconds = null;
        _recordedDuration = Duration.zero;
        _playbackPosition = Duration.zero;
        _playbackDuration = Duration.zero;
        _isPlaying = false;
        _hasAudioSource = false;
      });

      // Trigger auto-save to update the note (remove audio)
      _scheduleAutoSave();

      debugPrint('🔄 [VoiceNote] Ready to record again');
    } catch (e) {
      debugPrint('❌ [VoiceNote] Failed to replace recording: $e');
    }
  }

  /// Handle delete note
  Future<void> _handleDeleteNote(BuildContext context) async {
    if (_currentNoteId == null) return;
    final l10n = AppL10n.of(context);

    final confirmed = await showSketchConfirm(
      context: context,
      title: l10n.edDeleteNoteTitle,
      message: l10n.edDeleteNoteConfirm,
      confirmLabel: l10n.commonDelete,
      cancelLabel: l10n.commonCancel,
    );
    if (!confirmed || _currentNoteId == null) return;

    // Nothing may write the note back once it is gone: not the autosave
    // timer, not the save on close.
    _deleted = true;
    _autoSaveTimer?.cancel();

    // Delete based on note type
    switch (selectedNoteType) {
      case 'Title Content':
        await TextNoteService.deleteTextNote(_currentNoteId!);
        break;
      case 'Record Audio':
        await VoiceNoteService.deleteVoiceNote(_currentNoteId!);
        break;
      case 'Todo List':
        await TodoListNoteService.deleteTodoListNote(_currentNoteId!);
        break;
      case 'Reminder':
        await ReminderNoteService.deleteReminderNote(_currentNoteId!);
        break;
    }

    getIt<AnalyticsFacade>()
        .trackNoteDeleted(noteType: _noteTypeToKey(selectedNoteType));

    // Return to previous screen (or clear the detail pane when embedded)
    if (context.mounted) {
      _exitEditor(context);
    }
  }

  /// Show note info sheet
  void _showNoteInfo(BuildContext context) {
    if (_currentNoteId == null) return;
    final l10n = AppL10n.of(context);
    final typeLabel = switch (selectedNoteType) {
      'Title Content' => l10n.noteTypeText,
      'Todo List' => l10n.noteTypeChecklist,
      'Record Audio' => l10n.noteTypeVoice,
      'Reminder' => l10n.noteTypeReminder,
      _ => selectedNoteType,
    };

    showSketchSheet<void>(
      context: context,
      builder: (ctx) => SketchSheet(
        title: l10n.edNoteInfo,
        child: SketchGroup(
          margin: EdgeInsets.zero,
          children: [
            _InfoRow(label: l10n.edInfoType, value: typeLabel),
            _InfoRow(label: 'ID', value: _currentNoteId.toString()),
            _InfoRow(
              label: l10n.edInfoFolder,
              value: selectedFolders.isEmpty
                  ? l10n.edInfoNone
                  : selectedFolders.map((f) => f.displayName(l10n)).join(', '),
            ),
          ],
        ),
      ),
    );
  }

  /// Handle share note
  Future<void> _handleShareNote(BuildContext context) async {
    final title = _titleController.text.trim();
    String content = '';

    // Get content based on note type
    switch (selectedNoteType) {
      case 'Title Content':
        content =
            MarkdownEditor.controllerToMarkdown(_fleatherController).trim();
        break;
      case 'Todo List':
        content = _todoItems
            .map((item) => '${item.isCompleted ? '✓' : '○'} ${item.content}')
            .join('\n');
        break;
      case 'Reminder':
        content = _reminderDescriptionController.text.trim();
        if (_reminderTime != null) {
          content += '\nReminder: ${_reminderTime.toString()}';
        }
        break;
      default:
        content = '';
    }

    if (title.isEmpty && content.isEmpty) {
      final l10n = AppL10n.of(context);
      showWarningToast(
        context: context,
        title: l10n.edNothingToShare,
        description: l10n.edAddContentBeforeShare,
      );
      return;
    }

    SharePlus.instance.share(
      ShareParams(
        text: '$title\n\n$content',
        subject: title,
      ),
    );

    getIt<AnalyticsFacade>().trackNoteShared();
    PinpointHaptics.success();
  }

  // ============================================
  // Attachments (images and any other file)
  // ============================================

  /// Photo, camera, any file, or (text notes) the text scanner.
  Future<void> _showAddAttachmentSheet(BuildContext context) async {
    final l10n = AppL10n.of(context);
    final choice = await showSketchSheet<String>(
      context: context,
      builder: (ctx) => SketchSheet(
        title: l10n.attSheetTitle,
        child: SketchGroup(
          margin: EdgeInsets.zero,
          children: [
            SketchRow(
                icon: Icons.photo_library_outlined,
                label: l10n.attFromGallery,
                onTap: () => Navigator.pop(ctx, 'gallery')),
            SketchRow(
                icon: Icons.photo_camera_outlined,
                label: l10n.attTakePhoto,
                onTap: () => Navigator.pop(ctx, 'camera')),
            SketchRow(
                icon: Icons.attach_file_rounded,
                label: l10n.attAnyFile,
                onTap: () => Navigator.pop(ctx, 'file')),
            if (_isText)
              SketchRow(
                  icon: Icons.document_scanner_outlined,
                  label: l10n.edScanText,
                  onTap: () => Navigator.pop(ctx, 'ocr')),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == 'ocr') return _handleOcrScan(context);
    await _addAttachments(context, choice);
  }

  Future<void> _addAttachments(BuildContext context, String source) async {
    final noteUuid = await _ensureAttachmentNoteUuid();
    if (noteUuid == null || !context.mounted) return;

    final isPremium = PremiumService().isPremium;
    final limit = NoteAttachmentService.limitFor(isPremium: isPremium);
    final existing = await NoteAttachmentService.count(noteUuid);
    if (limit != null && existing >= limit) {
      if (context.mounted) await PremiumGateDialog.showFileAttachmentLimit(context, existing, limit);
      return;
    }

    final picked = <({String path, String name})>[];
    try {
      final picker = ImagePicker();
      switch (source) {
        case 'gallery':
          // Downscaled at pick time: full-size photos were an OOM source.
          for (final x in await picker.pickMultiImage(maxWidth: 2048, maxHeight: 2048, imageQuality: 85)) {
            picked.add((path: x.path, name: x.name));
          }
        case 'camera':
          final x = await picker.pickImage(
              source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 85);
          if (x != null) picked.add((path: x.path, name: x.name));
        case 'file':
          // file_picker 13: pickFiles() returns the list and allows several.
          for (final f in await FilePicker.pickFiles()) {
            if (f.path != null) picked.add((path: f.path!, name: f.name));
          }
        case 'shared':
          picked.addAll(widget.arguments!.initialFiles);
      }
    } catch (e) {
      debugPrint('⚠️ [CreateNoteV2] Attachment pick failed: $e');
      return;
    }
    if (picked.isEmpty || !context.mounted) return;

    final l10n = AppL10n.of(context);
    var count = existing;
    var skippedForLimit = false;
    for (final p in picked) {
      if (limit != null && count >= limit) {
        skippedForLimit = true;
        break;
      }
      if (await File(p.path).length() > NoteAttachmentService.maxBytes) {
        if (context.mounted) {
          showWarningToast(
              context: context, title: l10n.attTooLarge(p.name), description: l10n.attTooLargeBody);
        }
        continue;
      }
      await NoteAttachmentService.add(
        noteUuid: noteUuid,
        noteType: _isTodo ? 'todo' : 'text',
        sourcePath: p.path,
        fileName: p.name,
      );
      count++;
    }
    PinpointHaptics.success();
    if (skippedForLimit && context.mounted && limit != null) {
      await PremiumGateDialog.showFileAttachmentLimit(context, count, limit);
    }
  }

  /// The uuid attachments hang off. A brand-new note is saved first.
  Future<String?> _ensureAttachmentNoteUuid() async {
    if (_attachmentNoteUuid != null) return _attachmentNoteUuid;
    if (_currentNoteId == null) await _saveNote();
    if (_currentNoteId == null) return null;
    String? uuid;
    if (_isTodo) {
      uuid = _todoListNoteUuid;
    } else {
      uuid = (await TextNoteService.getTextNote(_currentNoteId!))?.uuid;
    }
    if (mounted) setState(() => _attachmentNoteUuid = uuid);
    return uuid;
  }

  Future<void> _openAttachment(NoteAttachmentEntity attachment) async {
    final path = attachment.localPath;
    if (path == null || !await File(path).exists() || !mounted) return;
    if (NoteAttachmentService.isImage(attachment.mimeType)) {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AttachmentImageViewer(path: path, title: attachment.fileName),
      ));
      return;
    }
    // Any other file opens through the system sheet (viewers, other apps).
    await SharePlus.instance.share(ShareParams(
      files: [XFile(path, mimeType: attachment.mimeType, name: attachment.fileName)],
    ));
  }

  Future<void> _removeAttachment(NoteAttachmentEntity attachment) async {
    await NoteAttachmentService.remove(attachment);
    PinpointHaptics.light();
  }

  /// OCR, step 1: check the quota, then pick an image into the scan card.
  Future<void> _handleOcrScan(BuildContext context) async {
    if (selectedNoteType != 'Title Content') return;

    final premiumService = PremiumService();
    if (!premiumService.canPerformOcrScan()) {
      PinpointHaptics.error();
      final remaining = premiumService.getRemainingOcrScans();
      await PremiumGateDialog.showOcrLimit(context, remaining);
      return;
    }

    try {
      final ImagePicker picker = ImagePicker();
      // Cap the long edge so a very large gallery image (e.g. 48MP) can't spike
      // memory / OOM while being read for OCR. 3000px keeps text crisp enough
      // for ML Kit recognition on normal photos; quality stays high (no
      // imageQuality downsizing) to preserve fine text edges.
      final XFile? image = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 3000,
        maxHeight: 3000,
      );

      if (image == null || !mounted) return;
      setState(() {
        _ocrImagePath = image.path;
        _ocrBusy = false;
      });
    } catch (e) {
      debugPrint('Error picking image for OCR: $e');
      PinpointHaptics.error();
      if (context.mounted) {
        showErrorToast(
          context: context,
          title: AppL10n.of(context).edOcrFailed,
          description: AppL10n.of(context).edOcrFailedBody,
        );
      }
    }
  }

  /// OCR, step 2 ("Extract text"): recognise and append to the note.
  Future<void> _extractOcrText() async {
    final path = _ocrImagePath;
    if (path == null || _ocrBusy) return;

    final premiumService = PremiumService();
    if (!premiumService.canPerformOcrScan()) {
      PinpointHaptics.error();
      await PremiumGateDialog.showOcrLimit(
          context, premiumService.getRemainingOcrScans());
      return;
    }

    setState(() => _ocrBusy = true);
    try {
      final String recognizedText = await OCRService.recognizeText(path);
      if (!mounted) return;

      if (recognizedText.isEmpty) {
        PinpointHaptics.error();
        setState(() => _ocrBusy = false);
        showErrorToast(
          context: context,
          title: AppL10n.of(context).edNoTextFound,
          description: AppL10n.of(context).edNoTextFoundBody,
        );
        return;
      }

      // Append into the live document. This used to serialize the document to
      // a JSON delta, string-concatenate the OCR text onto it, and parse the
      // result back: that produced invalid JSON, so the raw delta was dumped
      // into the note body as visible text, the document lost its trailing
      // line break (which later crashed the editor from the keyboard path),
      // and all existing formatting was destroyed. Replacing the controller
      // without setState also left the editor bound to the old one.
      //
      // Through the controller, not document.insert: the controller is what
      // notifies listeners, so the "Start writing" hint now hides and
      // autosave sees the change (inserting into the document directly left
      // the hint drawn over the extracted text).
      final document = _fleatherController.document;
      final hasExistingText = document.toPlainText().trim().isNotEmpty;
      _fleatherController.replaceText(
        document.length - 1, // Before the document's trailing line break.
        0,
        hasExistingText ? '\n\n$recognizedText' : recognizedText,
      );
      _scheduleAutoSave();

      await premiumService.incrementOcrScans();

      getIt<AnalyticsFacade>().trackOcrPerformed();
      PinpointHaptics.success();
      if (mounted) {
        setState(() {
          _ocrImagePath = null;
          _ocrBusy = false;
        });
        showSuccessToast(
          context: context,
          title: AppL10n.of(context).edTextExtracted,
          description: AppL10n.of(context).edTextExtractedBody,
        );
      }
    } catch (e) {
      debugPrint('Error performing OCR: $e');
      PinpointHaptics.error();
      if (mounted) {
        setState(() => _ocrBusy = false);
        showErrorToast(
          context: context,
          title: AppL10n.of(context).edOcrFailed,
          description: AppL10n.of(context).edOcrFailedBody,
        );
      }
    }
  }

  /// Show usage stats
  void _showUsageStats(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const UsageStatsBottomSheet(),
    );
  }
}

/// The checklist's outline chip: "Auto-saved", flashing "Saving…" while a
/// write is in flight.
class _AutoSaveChip extends StatelessWidget {
  const _AutoSaveChip({required this.saving});

  final ValueListenable<bool> saving;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final s = context.sketch;
    final t = context.type;
    return ValueListenableBuilder<bool>(
      valueListenable: saving,
      builder: (context, isSaving, _) => Semantics(
        liveRegion: true,
        child: AnimatedContainer(
          duration: SketchMotion.of(context, SketchMotion.base),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: ShapeDecoration(
            color: isSaving ? s.soft : Colors.transparent,
            shape: StadiumBorder(
              side: BorderSide(color: s.outline, width: SketchStroke.pastel),
            ),
          ),
          child: AnimatedSwitcher(
            duration:
                SketchMotion.of(context, const Duration(milliseconds: 150)),
            child: Center(
              key: ValueKey(isSaving),
              widthFactor: 1,
              child: Text(
                isSaving ? l10n.edSaving : l10n.edAutoSaved,
                style: t.chip.copyWith(fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = context.sketch;
    final t = context.type;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: t.bodySmall.copyWith(color: s.muted)),
          ),
          Expanded(child: Text(value, style: t.body)),
        ],
      ),
    );
  }
}

/// "Or start a: Checklist · Voice · Reminder", under a blank new text note.
class _StartAsRow extends StatelessWidget {
  const _StartAsRow({required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final l10n = AppL10n.of(context);
    final t = context.type;
    final s = context.sketch;
    Widget chip(String label, IconData icon, String type) => SketchChip(
          label: label,
          leading: Icon(icon, size: 16, color: s.ink),
          onTap: () => onPick(type),
        );
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l10n.edStartAs, style: t.caption.copyWith(color: s.muted)),
          chip(l10n.noteTypeChecklist, Icons.check_rounded, NewNote.checklist),
          chip(l10n.noteTypeVoice, Icons.mic_none_rounded, NewNote.voice),
          chip(l10n.noteTypeReminder, Icons.alarm_rounded, NewNote.reminder),
        ],
      ),
    );
  }
}
