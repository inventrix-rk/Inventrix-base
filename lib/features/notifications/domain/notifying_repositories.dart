import 'dart:async';

import 'package:inventrix/core/result/result.dart';
import 'package:inventrix/features/backup/domain/entities/backup_kind.dart';
import 'package:inventrix/features/backup/domain/entities/backup_record.dart';
import 'package:inventrix/features/backup/domain/repositories/backup_history_repository.dart';
import 'package:inventrix/features/notifications/domain/notification_center.dart';
import 'package:inventrix/features/settings/domain/entities/app_preferences.dart';
import 'package:inventrix/features/settings/domain/repositories/preferences_repository.dart';

/// Tells the notification centre about backups as the history records them,
/// so success is only ever reported for a backup that really finished.
final class NotifyingBackupHistory implements BackupHistoryRepository {
  /// Wraps [_inner].
  const NotifyingBackupHistory(this._inner, this._center);

  final BackupHistoryRepository _inner;
  final NotificationCenter Function() _center;

  @override
  Future<Result<void>> add(BackupRecord record) async {
    final result = await _inner.add(record);
    final succeeded = record.outcome == BackupOutcome.success;
    // Restores report themselves; a safety copy only matters if it fails.
    if (record.kind == BackupKind.backup ||
        (record.kind == BackupKind.safety && !succeeded)) {
      unawaited(
        _center().recordBackup(
          backupId: record.id,
          succeeded: succeeded,
          detail: record.errorMessage,
        ),
      );
    }
    return result;
  }

  @override
  Future<Result<List<BackupRecord>>> list() => _inner.list();

  @override
  Future<Result<BackupRecord>> getById(String id) => _inner.getById(id);

  @override
  Future<Result<void>> markExported(String id, DateTime at) async {
    final result = await _inner.markExported(id, at);
    unawaited(_center().sync());
    return result;
  }

  @override
  Future<Result<void>> clearStoredPath(String id) => _inner.clearStoredPath(id);
}

/// Reschedules after the reminder interval may have changed.
final class NotifyingPreferences implements PreferencesRepository {
  /// Wraps [_inner].
  const NotifyingPreferences(this._inner, this._center);

  final PreferencesRepository _inner;
  final NotificationCenter Function() _center;

  @override
  Future<Result<AppPreferences>> load() => _inner.load();

  @override
  Future<Result<void>> save(AppPreferences preferences) async {
    final result = await _inner.save(preferences);
    unawaited(_center().sync());
    return result;
  }
}
