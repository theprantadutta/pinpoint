import 'package:uuid/uuid.dart';

import '../database/database.dart';
import '../dtos/note_folder_dto.dart';
import '../generated/l10n/app_localizations.dart';
import '../models/folder_summary.dart';

/// The default folder every install has: stored as "Random" with a uuid v5
/// derived from that title, so every device and the server agree on it.
///
/// The stored title and uuid never change (sync matches on them). Only the
/// name shown to the person is localized, at display time: see
/// [folderDisplayName].
abstract final class DefaultFolder {
  /// The stored title. Never translate or rename this.
  static const String title = 'Random';

  /// UUID v5 namespace for folder uuids derived from their name.
  static const String uuidNamespace = '6ba7b810-9dad-11d1-80b4-00c04fd430c8';

  /// The deterministic uuid of the default folder.
  static final String uuid = const Uuid().v5(uuidNamespace, title);

  /// Whether a folder is the untouched default: the stored title is exactly
  /// "Random" and the uuid is the deterministic one. A renamed default, or an
  /// old "Random" with a random uuid, is shown as stored.
  static bool isDefault(String storedTitle, String? folderUuid) =>
      storedTitle == title && folderUuid == uuid;
}

/// The name to show for a folder. The default folder reads in the person's
/// language ("Notes", "Notas", ...); every other folder shows as stored.
String folderDisplayName(
        AppL10n l10n, String storedTitle, String? folderUuid) =>
    DefaultFolder.isDefault(storedTitle, folderUuid)
        ? l10n.folderDefaultName
        : storedTitle;

extension NoteFolderDisplayName on NoteFolder {
  String displayName(AppL10n l10n) =>
      folderDisplayName(l10n, noteFolderTitle, uuid);
}

extension NoteFolderDtoDisplayName on NoteFolderDto {
  String displayName(AppL10n l10n) => folderDisplayName(l10n, title, uuid);
}

extension FolderSummaryDisplayName on FolderSummary {
  String displayName(AppL10n l10n) => folder.displayName(l10n);
}
