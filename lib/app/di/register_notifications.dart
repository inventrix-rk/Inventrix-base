import 'package:get_it/get_it.dart';
import 'package:inventrix/core/database/app_database.dart';
import 'package:inventrix/features/backup/domain/repositories/backup_history_repository.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';
import 'package:inventrix/features/notifications/data/device_storage.dart';
import 'package:inventrix/features/notifications/data/sql_notification_repository.dart';
import 'package:inventrix/features/notifications/domain/notification_center.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';
import 'package:inventrix/features/notifications/presentation/bloc/notifications_cubit.dart';
import 'package:inventrix/features/settings/domain/repositories/preferences_repository.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// Registers the notification centre. Call before the features whose
/// repositories report to it.
void registerNotifications(GetIt locator, LocalNotifier notifier) {
  final log = Logger('notifications');
  // Asking for free space starts a process on Windows: not on every sync.
  int? space;
  DateTime? measured;
  Future<int?> storage() async {
    final last = measured;
    if (last == null ||
        DateTime.now().difference(last) >= const Duration(hours: 12)) {
      measured = DateTime.now();
      space = await freeBytes((await getApplicationDocumentsDirectory()).path);
    }
    return space;
  }

  locator
    ..registerLazySingleton<NotificationCenter>(() {
      final license = locator.isRegistered<LicenseService>()
          ? locator<LicenseService>()
          : null;
      final updates = locator.isRegistered<UpdateService>()
          ? locator<UpdateService>()
          : null;
      return NotificationCenter(
        repository: SqlNotificationRepository(locator<AppDatabase>()),
        notifier: notifier,
        triggers: [
          if (license != null) license.changes,
          if (updates != null) updates.changes,
        ],
        onError: (error, stackTrace) =>
            log.warning('Notification problem', error, stackTrace),
        facts: () => _facts(locator, license, updates, storage),
      );
    }, dispose: (center) => center.dispose())
    ..registerLazySingleton<NotificationsCubit>(
      () => NotificationsCubit(locator<NotificationCenter>()),
      dispose: (cubit) => cubit.close(),
    );
}

Future<ReminderFacts> _facts(
  GetIt locator,
  LicenseService? license,
  UpdateService? updates,
  Future<int?> Function() storage,
) async {
  final preferences =
      (await locator<PreferencesRepository>().load()).valueOrNull;
  DateTime? exported;
  final records =
      (await locator<BackupHistoryRepository>().list()).valueOrNull;

  for (final record in records ?? const []) {
    final at = record.exportedAt as DateTime?;
    if (at != null && (exported == null || at.isAfter(exported))) {
      exported = at;
    }
  }
  final status = updates?.status;
  return (
    license: license?.current.license,
    // Without the history there is nothing to base a reminder on.
    backupIntervalDays: records == null
        ? 0
        : preferences?.backupReminderDays ?? 0,
    lastExportedAt: exported,
    update: status?.available,
    updateRequired: status?.required ?? false,
    freeBytes: await storage(),
  );
}
