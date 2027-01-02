import 'dart:io';

import 'package:inventrix/features/backup/domain/entities/backup_format.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// Deletes the files that hold business data. The database must be closed.
///
/// On Windows the app's folder is the user's own *Documents* folder, which
/// has other people's files and folders in it. So only files with names this
/// app generates are removed, and a folder only once it is empty.
final class FileDataWiper {
  /// Creates a wiper. [documents] holds the data; [databaseFileName] is the
  /// live database in it.
  FileDataWiper({required this.documents, required this.databaseFileName});

  /// Folder of the data.
  final Directory documents;

  /// For example `inventory_management.sqlite`.
  final String databaseFileName;

  final Logger _log = Logger('FileDataWiper');

  static final RegExp _backup = RegExp(
    r'^inventrix_(backup|safety)_\d{8}_\d{6}(_\d+)?\.'
    '${BackupFormat.fileExtension}'
    r'(\.tmp|\.part)?$',
  );
  static final RegExp _export = RegExp(
    r'^Inventrix_Audit_Export_\d{8}_\d{6}_\w{6}\.(zip|xlsx|pdf|csv)(\.part)?$',
  );
  // Logos, product pictures and receipts: <time>_<uuid>.<extension>.
  static final RegExp _attachment = RegExp(
    r'^(logo_)?\d+_[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}\.\w+$',
  );

  File get _database => File(p.join(documents.path, databaseFileName));

  /// Written before a wipe, so an interrupted one is finished at the next
  /// start instead of leaving half of the data.
  File get _marker =>
      File(p.join(documents.path, '$databaseFileName.delete-all'));

  /// Whether a wipe was started and not finished.
  Future<bool> get pending => _marker.exists();

  /// Deletes everything. Throws only if the database itself could not be
  /// deleted, in which case nothing was removed.
  Future<void> wipe() async {
    await _marker.writeAsString('', flush: true);
    try {
      // The database goes first: if that fails, all is as before.
      if (await _database.exists()) {
        await _database.delete();
      }
    } on Object {
      await _marker.delete();
      rethrow;
    }

    // Journals and the copies kept by upgrades, encryption and restores.
    await _deleteFiles(
      documents,
      (name) =>
          name != p.basename(_marker.path) &&
          (name.startsWith('$databaseFileName.') ||
              name.startsWith('$databaseFileName-') ||
              name == 'restore_journal.json' ||
              name == 'restore_journal.json.tmp'),
    );
    await _clearFolder('backups', _backup);
    await _clearFolder('exports', _export);
    for (final folder in ['attachments', 'product_images']) {
      await _clearFolder(folder, _attachment);
      await _clearFolder('$folder.pre_restore', _attachment);
    }
    await _clearStaging();
    await _marker.delete();
  }

  Future<void> _clearFolder(String name, RegExp ours) async {
    final folder = Directory(p.join(documents.path, name));
    await _deleteFiles(folder, ours.hasMatch);
    await _deleteIfEmpty(folder);
  }

  // Unpacked backups waiting to be restored.
  Future<void> _clearStaging() async {
    final staging = Directory(p.join(documents.path, 'restore_staging'));
    try {
      if (!await staging.exists()) {
        return;
      }
      await for (final entry in staging.list(followLinks: false)) {
        if (entry is Directory &&
            p.basename(entry.path).startsWith('restore_')) {
          await entry.delete(recursive: true);
        }
      }
    } on FileSystemException catch (error) {
      _log.warning('Could not clear ${staging.path}', error);
    }
    await _deleteIfEmpty(staging);
  }

  /// One file that cannot be deleted must not keep the others.
  Future<void> _deleteFiles(
    Directory folder,
    bool Function(String name) matches,
  ) async {
    try {
      if (!await folder.exists()) {
        return;
      }
      await for (final entry in folder.list(followLinks: false)) {
        if (entry is File && matches(p.basename(entry.path))) {
          try {
            await entry.delete();
          } on FileSystemException catch (error) {
            _log.warning('Could not delete ${entry.path}', error);
          }
        }
      }
    } on FileSystemException catch (error) {
      _log.warning('Could not read ${folder.path}', error);
    }
  }

  Future<void> _deleteIfEmpty(Directory folder) async {
    try {
      if (await folder.exists() && await folder.list().isEmpty) {
        await folder.delete();
      }
    } on FileSystemException catch (error) {
      _log.warning('Could not remove ${folder.path}', error);
    }
  }
}
