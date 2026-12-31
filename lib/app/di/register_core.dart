import 'package:drift/drift.dart';
import 'package:get_it/get_it.dart';
import 'package:inventrix/core/database/app_database.dart';
import 'package:inventrix/core/database/database_provider.dart';
import 'package:inventrix/core/database/database_session.dart';
import 'package:inventrix/core/database/license_write_guard.dart';
import 'package:inventrix/core/database/drift_transaction_runner.dart';
import 'package:inventrix/core/services/clock.dart';
import 'package:inventrix/core/services/id_generator.dart';
import 'package:inventrix/core/services/transaction_runner.dart';
import 'package:inventrix/core/services/uuid_id_generator.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';

/// Registers infrastructure shared by every feature.
///
/// Pass [database] in tests to use an in-memory database; in the app pass
/// the unlocked [session] (the database is never opened without a key). The database is
/// closed when the locator is reset.
void registerCore(
  GetIt locator, {
  AppDatabase? database,
  DatabaseSession? session,
  LicenseService? license,
}) {
  final guard = license == null
      ? null
      : LicenseWriteGuard(() => license.current.canWrite);
  if (license != null && guard != null) {
    locator
      ..registerSingleton<LicenseService>(license)
      ..registerSingleton<LicenseWriteGuard>(guard);
  }
  QueryExecutor guarded(QueryExecutor executor) =>
      guard == null ? executor : executor.interceptWith(guard);
  locator
    ..registerLazySingleton<AppDatabase>(
      () =>
          database ??
          AppDatabase(
            guarded(
              openAppDatabaseConnection(
                session ??
                    (throw StateError(
                      'The encrypted database session is missing; the app must '
                      'unlock the database before registering dependencies.',
                    )),
              ),
            ),
          ),
      dispose: (db) => db.close(),
    )
    ..registerLazySingleton<TransactionRunner>(
      () => DriftTransactionRunner(
        locator<AppDatabase>(),
        ids: locator<IdGenerator>(),
      ),
    )
    ..registerLazySingleton<Clock>(() => const SystemClock())
    ..registerLazySingleton<IdGenerator>(UuidIdGenerator.new);
}
