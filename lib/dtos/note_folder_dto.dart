class NoteFolderDto {
  final int id;
  final String title;

  /// The folder's sync uuid, when the DTO was built from a database row.
  /// `folderDisplayName` needs it to recognise the default folder.
  final String? uuid;

  NoteFolderDto({
    required this.id,
    required this.title,
    this.uuid,
  });
}
