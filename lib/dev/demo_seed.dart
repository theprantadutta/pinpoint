import 'dart:io';

import 'dart:convert';

import 'package:drift/drift.dart' hide Column;
import 'package:fleather/fleather.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/database.dart';
import '../dtos/note_folder_dto.dart';
import '../service_locators/init_service_locators.dart';
import '../widgets/markdown_toolbar.dart';
import '../services/drift_note_folder_service.dart';
import '../services/drift_note_service.dart';
import '../services/reminder_note_service.dart';
import '../services/text_note_service.dart';
import '../services/todo_list_note_service.dart';
import '../services/voice_note_service.dart';

/// Demo content for design QA and store screenshots.
///
/// Compiled in only for debug builds started with
/// `--dart-define=PINPOINT_SEED_DEMO=true`, and runs once per install. It
/// writes through the normal services, so the notes are encrypted and synced
/// like any other — seed a test account, not a real one.
///
/// `--dart-define=PINPOINT_SEED_LOCALE=es|pt|en` (default `en`) picks the
/// language of the content. It does not change the app's language: set that
/// on the device or in Settings. No real people or private addresses: the
/// address note uses a famous public place.
class DemoSeed {
  DemoSeed._();

  static const bool enabled =
      kDebugMode && bool.fromEnvironment('PINPOINT_SEED_DEMO');

  /// The `PINPOINT_SEED_LOCALE` define, as given.
  static const String requestedLocale =
      String.fromEnvironment('PINPOINT_SEED_LOCALE', defaultValue: 'en');

  static const String _doneKey = 'dev_demo_seed_done_v2';

  static Future<void> runOnceIfEnabled() async {
    if (!enabled) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_doneKey) ?? false) return;
    await prefs.setBool(_doneKey, true);
    try {
      await _seed(contentFor(requestedLocale));
      debugPrint('🌱 [DemoSeed] Demo content created ($requestedLocale)');
    } catch (e, st) {
      debugPrint('🌱 [DemoSeed] Failed: $e\n$st');
    }
  }

  /// The demo content for [locale] (`en`, `es` or `pt`; anything else, or a
  /// region such as `es-AR`, falls back by language, then to English).
  static DemoContent contentFor(String locale) =>
      switch (locale.toLowerCase().split(RegExp('[-_]')).first) {
        'es' => _es,
        'pt' => _pt,
        _ => _en,
      };

  static Future<NoteFolderDto> _folder(String title) async {
    final existing = await DriftNoteFolderService.watchFolders().first;
    for (final f in existing) {
      if (f.noteFolderTitle.toLowerCase() == title.toLowerCase()) {
        return NoteFolderDto(
            id: f.noteFolderId, title: f.noteFolderTitle, uuid: f.uuid);
      }
    }
    return DriftNoteFolderService.insertNoteFolder(title);
  }

  static Future<void> _seed(DemoContent c) async {
    // The default folder (stored as "Random", shown as "Notes" / "Notas" in
    // the app's language) plus four user folders: five, the free plan's cap.
    final notes = await DriftNoteFolderService.ensureDefaultFolder();
    final study = await _folder(c.studyFolder);
    final gym = await _folder(c.gymFolder);
    final work = await _folder(c.workFolder);
    final sports = await _folder(c.sportsFolder);

    final db = getIt<AppDatabase>();

    // Idempotent by title: re-running updates the body and colour of an
    // existing demo note instead of duplicating it.
    Future<void> text(String title, String body, List<NoteFolderDto> folders,
        {String? color, bool pinned = false}) async {
      final existing = await (db.select(db.textNotesV2)
            ..where((t) => t.title.equals(title) & t.isDeleted.equals(false)))
          .getSingleOrNull();
      final int id;
      if (existing != null) {
        id = existing.id;
        await TextNoteService.updateTextNote(
            noteId: id, content: body, isPinned: pinned);
      } else {
        id = await TextNoteService.createTextNote(
            title: title, content: body, folders: folders, isPinned: pinned);
      }
      if (color != null) await DriftNoteService.setNoteColor(id, 'text', color);
    }

    Future<bool> exists(String title) async =>
        await (db.select(db.todoListNotesV2)
                  ..where((t) => t.title.equals(title)))
                .getSingleOrNull() !=
            null ||
        await (db.select(db.voiceNotesV2)..where((t) => t.title.equals(title)))
                .getSingleOrNull() !=
            null ||
        await (db.select(db.reminderNotesV2)
                  ..where((t) => t.title.equals(title)))
                .getSingleOrNull() !=
            null;

    Future<void> todo(DemoChecklist list, List<NoteFolderDto> folders,
        {String? color}) async {
      if (await exists(list.title)) return;
      final id = await TodoListNoteService.createTodoListNote(
          title: list.title,
          folders: folders,
          initialItems: [...list.open, ...list.done]);
      final items = await TodoListNoteService.watchTodoItems(id).first;
      for (final item in items) {
        if (list.done.contains(item.content)) {
          await TodoListNoteService.toggleTodoItemCompletion(item.id);
        }
      }
      if (color != null) await DriftNoteService.setNoteColor(id, 'todo', color);
    }

    // Oldest first: the newest note ends up at the top of the grid.
    await text(c.outlineTitle, c.outlineBody, [study], color: 'yellow');
    await todo(c.studyList, [study]);
    await text(c.matchTitle, c.matchBody, [sports], color: 'pink');
    await text(c.workTitle, c.workBody, [work], color: 'mint');
    await todo(c.groceries, [notes]);
    await text(c.weekendTitle, c.weekendBody, [notes], color: 'sky');
    await todo(c.quickList, [notes]);
    await text(c.addressTitle, c.addressBody, [notes],
        color: 'lavender', pinned: true);
    await text(c.ideasTitle, c.ideasBody, [notes]);

    if (!await exists(c.voiceTitle)) {
      final audio = await _silentWav();
      await VoiceNoteService.createVoiceNote(
        title: c.voiceTitle,
        audioFilePath: audio,
        folders: [gym],
        durationSeconds: 42,
      );
    }

    if (!await exists(c.reminderTitle)) {
      var at = DateTime.now();
      at = DateTime(at.year, at.month, at.day, 18);
      if (at.isBefore(DateTime.now())) at = at.add(const Duration(days: 1));
      await ReminderNoteService.createReminderNote(
        title: c.reminderTitle,
        notificationTitle: c.reminderTitle,
        notificationContent: c.reminderBody,
        reminderTime: at,
        folders: [work],
      );
    }
  }

  // ---- Content, one per language ----

  static final DemoContent _en = DemoContent(
    studyFolder: 'Study',
    gymFolder: 'Workout',
    workFolder: 'Work',
    sportsFolder: 'Sports',
    addressTitle: 'Important Address',
    addressBody: _rich([
      _p([_s('221B Baker Street, London', bold: true)]),
      _p([_s('Ring twice, ask for Mrs Hudson')]),
    ]),
    groceries: const DemoChecklist('Groceries',
        open: ['Buy milk', 'Eggs, a dozen', 'Avocados'],
        done: ['Bread', 'Coffee beans']),
    outlineTitle: 'Essay outline',
    outlineBody: _rich([
      _h1('Intro'),
      _li('Hook with a question'),
      _li('Thesis in one line'),
      _h1('Body'),
      _li('Three arguments, one per paragraph'),
      _h1('Conclusion'),
      _li('Answer the opening question'),
    ]),
    studyList: const DemoChecklist('Calculus set',
        open: ['Problems 1–10', 'Review limits'], done: ['Read chapter 4']),
    weekendTitle: 'Weekend',
    weekendBody: _rich([
      _p([_s('Picnic in the park on Saturday.')]),
      _p([
        _s('Watch '),
        _s('Across the Spider-Verse', italic: true),
        _s(' again on Sunday.'),
      ]),
    ]),
    workTitle: 'Q4 planning',
    workBody: _rich([
      _li('Ship the redesign'),
      _li('Hire a designer'),
      _li('Cut the backlog in half'),
    ]),
    matchTitle: 'Match schedule',
    matchBody: _rich([
      _p([_s('Saturday 10:00', bold: true), _s(' vs Rovers')]),
      _p([_s('Bring the blue kit')]),
    ]),
    quickList: const DemoChecklist('To-dos',
        open: ['Call the dentist'], done: ['Pay the electricity bill']),
    ideasTitle: 'Loose ideas',
    ideasBody: _rich([
      _p([
        _s('Some words are '),
        _s('bold', bold: true),
        _s(', some are '),
        _s('italic', italic: true),
        _s(', some are '),
        _s('highlighted', highlight: true),
        _s(' and some are '),
        _s('both', bold: true, italic: true),
        _s('.'),
      ]),
      _h2('Worth remembering'),
      _li("Progress is often invisible while you're making it."),
      _li('Most projects look like a mess until they work.'),
      _li('Keep shipping.'),
    ]),
    voiceTitle: 'Leg day',
    reminderTitle: 'Stand-up',
    reminderBody: 'Share the redesign progress',
  );

  /// Latin American Spanish: neutral, with an Argentine and Mexican touch.
  static final DemoContent _es = DemoContent(
    studyFolder: 'Estudio',
    gymFolder: 'Gimnasio',
    workFolder: 'Trabajo',
    sportsFolder: 'Fútbol',
    addressTitle: 'Dirección',
    addressBody: _rich([
      _p([_s('Av. 9 de Julio, Buenos Aires', bold: true)]),
      _p([_s('Nos vemos frente al Obelisco')]),
    ]),
    groceries: const DemoChecklist('Súper',
        open: ['Leche', 'Docena de huevos', 'Aguacates'],
        done: ['Pan', 'Café', 'Yerba']),
    outlineTitle: 'Ensayo de historia',
    outlineBody: _rich([
      _h1('Introducción'),
      _li('Empezar con una pregunta'),
      _li('La tesis en una línea'),
      _h1('Desarrollo'),
      _li('Tres argumentos, uno por párrafo'),
      _h1('Cierre'),
      _li('Responder la pregunta inicial'),
    ]),
    studyList: const DemoChecklist('Tarea de mate',
        open: ['Ejercicios 1 al 10', 'Repasar límites'],
        done: ['Leer el capítulo 4']),
    weekendTitle: 'Plan de finde',
    weekendBody: _rich([
      _p([_s('Asado el domingo con amigos.')]),
      _p([
        _s('Ver '),
        _s('Coco', italic: true),
        _s(' otra vez con los chicos.'),
      ]),
    ]),
    workTitle: 'Plan del trimestre',
    workBody: _rich([
      _li('Lanzar la nueva versión'),
      _li('Sumar a alguien de diseño'),
      _li('Cerrar los pendientes viejos'),
    ]),
    matchTitle: 'Partido del sábado',
    matchBody: _rich([
      _p([_s('Sábado 10:00', bold: true), _s(' vs. Deportivo Norte')]),
      _p([_s('Llevar la camiseta azul')]),
    ]),
    quickList: const DemoChecklist('Pendientes',
        open: ['Llamar al dentista'], done: ['Pagar la luz']),
    ideasTitle: 'Ideas sueltas',
    ideasBody: _rich([
      _p([
        _s('Algunas palabras van en '),
        _s('negrita', bold: true),
        _s(', otras en '),
        _s('cursiva', italic: true),
        _s(', otras '),
        _s('resaltadas', highlight: true),
        _s(' y algunas en '),
        _s('las dos', bold: true, italic: true),
        _s('.'),
      ]),
      _h2('Para recordar'),
      _li('El progreso casi nunca se nota mientras pasa.'),
      _li('Todo proyecto parece un caos hasta que funciona.'),
      _li('Seguir adelante.'),
    ]),
    voiceTitle: 'Día de piernas',
    reminderTitle: 'Reunión de equipo',
    reminderBody: 'Contar cómo va la nueva versión',
  );

  /// Brazilian Portuguese.
  static final DemoContent _pt = DemoContent(
    studyFolder: 'Estudos',
    gymFolder: 'Academia',
    workFolder: 'Trabalho',
    sportsFolder: 'Futebol',
    addressTitle: 'Endereço',
    addressBody: _rich([
      _p([_s('Av. Paulista, São Paulo', bold: true)]),
      _p([_s('Encontro em frente ao MASP')]),
    ]),
    groceries: const DemoChecklist('Mercado',
        open: ['Leite', 'Uma dúzia de ovos', 'Pão de queijo'],
        done: ['Pão', 'Café']),
    outlineTitle: 'Redação de história',
    outlineBody: _rich([
      _h1('Introdução'),
      _li('Começar com uma pergunta'),
      _li('A tese em uma frase'),
      _h1('Desenvolvimento'),
      _li('Três argumentos, um por parágrafo'),
      _h1('Conclusão'),
      _li('Responder à pergunta inicial'),
    ]),
    studyList: const DemoChecklist('Lista de matemática',
        open: ['Exercícios 1 a 10', 'Revisar limites'],
        done: ['Ler o capítulo 4']),
    weekendTitle: 'Fim de semana',
    weekendBody: _rich([
      _p([_s('Churrasco no domingo com a galera.')]),
      _p([
        _s('Ver '),
        _s('Central do Brasil', italic: true),
        _s(' de novo.'),
      ]),
    ]),
    workTitle: 'Metas do trimestre',
    workBody: _rich([
      _li('Lançar a nova versão'),
      _li('Contratar alguém de design'),
      _li('Fechar as pendências antigas'),
    ]),
    matchTitle: 'Jogo de sábado',
    matchBody: _rich([
      _p([_s('Sábado, 10h', bold: true), _s(' x Atlético Norte')]),
      _p([_s('Levar a camisa azul')]),
    ]),
    quickList: const DemoChecklist('Pendências',
        open: ['Ligar para o dentista'], done: ['Pagar a conta de luz']),
    ideasTitle: 'Ideias soltas',
    ideasBody: _rich([
      _p([
        _s('Algumas palavras estão em '),
        _s('negrito', bold: true),
        _s(', outras em '),
        _s('itálico', italic: true),
        _s(', outras '),
        _s('destacadas', highlight: true),
        _s(' e algumas '),
        _s('nos dois', bold: true, italic: true),
        _s('.'),
      ]),
      _h2('Para lembrar'),
      _li('O progresso quase nunca aparece enquanto acontece.'),
      _li('Todo projeto parece uma bagunça até funcionar.'),
      _li('Seguir em frente.'),
    ]),
    voiceTitle: 'Treino de perna',
    reminderTitle: 'Reunião de equipe',
    reminderBody: 'Mostrar como está a nova versão',
  );

  // ---- Fleather delta builders (the editor stores bodies as delta JSON) ----

  static String _rich(List<List<Map<String, dynamic>>> lines) =>
      jsonEncode([for (final l in lines) ...l]);

  static Map<String, dynamic> _op(String text, [Map<String, dynamic>? attrs]) =>
      {
        'insert': text,
        if (attrs != null && attrs.isNotEmpty) 'attributes': attrs
      };

  static Map<String, dynamic> _s(String text,
      {bool bold = false, bool italic = false, bool highlight = false}) {
    final a = <String, dynamic>{};
    if (bold) a.addAll(ParchmentAttribute.bold.toJson());
    if (italic) a.addAll(ParchmentAttribute.italic.toJson());
    if (highlight) {
      a.addAll(ParchmentAttribute.backgroundColor
          .withColor(MarkdownToolbar.highlightBackground)
          .toJson());
      a.addAll(ParchmentAttribute.foregroundColor
          .withColor(MarkdownToolbar.highlightForeground)
          .toJson());
    }
    return _op(text, a);
  }

  static List<Map<String, dynamic>> _p(List<Map<String, dynamic>> spans) =>
      [...spans, _op('\n')];

  static List<Map<String, dynamic>> _h1(String t) =>
      [_op(t), _op('\n', ParchmentAttribute.h1.toJson())];

  static List<Map<String, dynamic>> _h2(String t) =>
      [_op(t), _op('\n', ParchmentAttribute.h2.toJson())];

  static List<Map<String, dynamic>> _li(String t) =>
      [_op(t), _op('\n', ParchmentAttribute.ul.toJson())];

  /// One second of 8 kHz mono silence, so the voice note has a real file.
  static Future<String> _silentWav() async {
    const rate = 8000;
    final data = Uint8List(rate);
    final header = ByteData(44)
      ..setUint32(0, 0x52494646) // RIFF
      ..setUint32(4, 36 + data.length, Endian.little)
      ..setUint32(8, 0x57415645) // WAVE
      ..setUint32(12, 0x666d7420) // fmt
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate, Endian.little)
      ..setUint16(32, 1, Endian.little)
      ..setUint16(34, 8, Endian.little)
      ..setUint32(36, 0x64617461) // data
      ..setUint32(40, data.length, Endian.little);
    for (var i = 0; i < data.length; i++) {
      data[i] = 128;
    }
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/demo_leg_day.wav');
    await file.writeAsBytes([...header.buffer.asUint8List(), ...data]);
    return file.path;
  }
}

/// A demo checklist: unchecked items first, then the ticked ones.
class DemoChecklist {
  const DemoChecklist(this.title, {required this.open, required this.done});

  final String title;
  final List<String> open;
  final List<String> done;
}

/// One language's demo content. Bodies are Fleather delta JSON.
class DemoContent {
  const DemoContent({
    required this.studyFolder,
    required this.gymFolder,
    required this.workFolder,
    required this.sportsFolder,
    required this.addressTitle,
    required this.addressBody,
    required this.groceries,
    required this.outlineTitle,
    required this.outlineBody,
    required this.studyList,
    required this.weekendTitle,
    required this.weekendBody,
    required this.workTitle,
    required this.workBody,
    required this.matchTitle,
    required this.matchBody,
    required this.quickList,
    required this.ideasTitle,
    required this.ideasBody,
    required this.voiceTitle,
    required this.reminderTitle,
    required this.reminderBody,
  });

  /// User folders, created by name (the default folder comes on its own).
  final String studyFolder;
  final String gymFolder;
  final String workFolder;
  final String sportsFolder;

  final String addressTitle;
  final String addressBody;
  final DemoChecklist groceries;
  final String outlineTitle;
  final String outlineBody;
  final DemoChecklist studyList;
  final String weekendTitle;
  final String weekendBody;
  final String workTitle;
  final String workBody;
  final String matchTitle;
  final String matchBody;
  final DemoChecklist quickList;
  final String ideasTitle;
  final String ideasBody;
  final String voiceTitle;
  final String reminderTitle;
  final String reminderBody;

  List<String> get userFolders =>
      [studyFolder, gymFolder, workFolder, sportsFolder];
}
