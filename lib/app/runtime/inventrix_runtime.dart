import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:inventrix/app/di/injection.dart';
import 'package:inventrix/core/constants/app_constants.dart';
import 'package:inventrix/core/database/app_database.dart';
import 'package:inventrix/core/database/database_session.dart';
import 'package:inventrix/core/database/encrypted_database_opener.dart';
import 'package:inventrix/core/database/license_write_guard.dart';
import 'package:inventrix/core/database/migration_safety.dart';
import 'package:inventrix/core/database/sqlcipher_gateway_impl.dart';
import 'package:inventrix/core/security/secret_store.dart';
import 'package:inventrix/core/security/secure_storage_secret_store.dart';
import 'package:inventrix/features/backup/data/services/file_restore_journal_store.dart';
import 'package:inventrix/features/backup/data/services/file_restore_swapper.dart';
import 'package:inventrix/features/backup/domain/entities/restore_notice.dart';
import 'package:inventrix/features/backup/domain/repositories/app_runtime.dart';
import 'package:inventrix/features/backup/domain/usecases/recover_restore.dart';
import 'package:inventrix/features/customers/domain/usecases/ensure_walk_in_customer.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';
import 'package:inventrix/features/notifications/domain/notification_center.dart';
import 'package:inventrix/features/notifications/domain/notification_ports.dart';
import 'package:inventrix/features/settings/data/services/file_data_wiper.dart';
import 'package:inventrix/features/settings/domain/services/data_eraser.dart';
import 'package:inventrix/features/settings/presentation/bloc/settings_cubit.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:inventrix/features/updates/presentation/bloc/update_cubit.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// What the app is currently showing.
enum RuntimePhase {
  /// Not started yet.
  starting,

  /// Normal operation.
  running,

  /// A restore holds the app: services are stopped.
  restarting,

  /// The database could not be opened.
  failed,
}

/// Owns the app's service graph so a restore can stop everything, swap the
/// database files and start again.
///
/// It lives **outside** the service locator (the locator is reset while it
/// runs). `InventrixHost` rebuilds the UI whenever it changes.
final class InventrixRuntime extends ChangeNotifier
    implements AppRuntime, DataEraser {
  /// Creates the runtime on [locator] (default: the global one).
  InventrixRuntime({
    GetIt? locator,
    Future<DatabaseOpening> Function()? openDatabase,
    Future<Directory> Function()? documents,
    this.license,
    this.updates,
    this.updateScreen,
    this.notifier,
  }) : _locator = locator ?? getIt,
       _openDatabase = openDatabase ?? _openSecureDatabase,
       _documents = documents ?? getApplicationDocumentsDirectory;

  final Future<Directory> Function() _documents;

  bool _erasing = false;

  /// Whether the app is restarting because its data is being deleted.
  bool get erasing => _erasing;

  /// Licence of this installation; outlives restores. `null` disables
  /// licensing (tests and platforms that are not sold).
  final LicenseService? license;

  /// Release information; outlives restores, like [license].
  final UpdateService? updates;

  /// Controller of the update screen; set before [start].
  UpdateCubit? updateScreen;

  /// Device notifications; set before [start]. `null` disables the centre.
  final LocalNotifier? notifier;

  /// The notification centre of the running app.
  NotificationCenter? get notifications =>
      _phase == RuntimePhase.running &&
          _locator.isRegistered<NotificationCenter>()
      ? _locator<NotificationCenter>()
      : null;

  String? _pendingRoute;

  /// Opens a screen from a tapped notification, now or once the app runs.
  void openRoute(String route) {
    final router = _router;
    if (router == null) {
      _pendingRoute = route;
    } else {
      router.go(route);
    }
  }

  final GetIt _locator;
  final Future<DatabaseOpening> Function() _openDatabase;
  String? _failureMessage;
  final Logger _log = Logger('InventrixRuntime');

  RuntimePhase _phase = RuntimePhase.starting;
  GoRouter? _router;
  int _generation = 0;
  RestoreNotice? _notice;

  /// Current phase.
  RuntimePhase get phase => _phase;

  /// Router of the running app.
  GoRouter? get router => _router;

  /// Settings (theme and formats) of the running app; `null` before start.
  SettingsCubit? get settings =>
      _phase == RuntimePhase.running ? _locator<SettingsCubit>() : null;

  /// User-safe explanation when [phase] is [RuntimePhase.failed] and the cause
  /// is known (for example a missing encryption key).
  String? get failureMessage => _failureMessage;

  /// Incremented on every start; used as the UI key so state never leaks
  /// from before a restore.
  int get generation => _generation;

  /// Returns the pending one-time notice and forgets it.
  RestoreNotice? takeNotice() {
    final notice = _notice;
    _notice = null;
    return notice;
  }

  @override
  Future<void> start() async {
    // A start that follows [shutDown] in the same process is a restore
    // starting the app again on the restored data (or on the old data after
    // an abort). It is not a new launch after a crash, and at that moment the
    // journal still says "swapping" until the restore commits. Running the
    // crash recovery here would undo the restore that is in progress.
    final restartInProcess = _phase == RuntimePhase.restarting;
    try {
      if (!restartInProcess) {
        // Finish a "delete all data" that was cut off.
        final wiper = await _wiper();
        if (await wiper.pending) {
          await wiper.wipe();
        }
        // Before the database is opened: undo a restore that was
        // interrupted by a crash or a killed app.
        await RecoverInterruptedRestore(
          journal: FileRestoreJournalStore(getApplicationDocumentsDirectory),
          swapper: FileRestoreSwapper(),
        )();
      }
      _failureMessage = null;
      if (!restartInProcess) {
        await license?.load();
        // A required update already known applies offline too.
        await updates?.load();
      }
      // Unlock (or create, or migrate) the encrypted database first. This
      // never deletes or resets anything when the key is missing or wrong.
      final opening = await _openDatabase();
      // Before a schema upgrade, keep a copy to go back to.
      await opening.safety?.preserve();
      await configureDependencies(
        locator: _locator,
        runtime: this,
        session: opening.session,
        license: license,
        updates: updates,
        updateScreen: updateScreen,
        notifier: notifier,
      );
      try {
        await _locator<AppDatabase>().initialize();
        await opening.assertEncryptedOnDisk();
      } on Object {
        if (opening.safety?.active ?? false) {
          await closeDatabase();
          await opening.safety!.rollback();
          _failureMessage =
              'Your data could not be converted for this version, so it was '
              'left as it was. Free some storage space and restart the app, '
              'or contact support. Do not uninstall the app.';
        }
        rethrow;
      }
      await opening.safety?.commit();
      try {
        // The built-in customer of counter sales. Created only when missing.
        await _locator<EnsureWalkInCustomer>()();
      } on Object catch (error, stackTrace) {
        // The sales form creates it on demand too; never block start-up.
        _log.warning(
          'Could not prepare the walk-in customer',
          error,
          stackTrace,
        );
      }
      // From here on, business changes need a valid licence.
      if (license != null) {
        _locator<LicenseWriteGuard>().arm();
      }
      try {
        // Keeps a message already waiting, such as a failed deletion.
        _notice = await _locator<ReconcileRestoreJournal>()() ?? _notice;
      } on Object catch (error, stackTrace) {
        // The history is informative; never block start-up on it.
        _log.warning('Could not reconcile restore journal', error, stackTrace);
      }
      try {
        // Theme and date/number styles must be known before the first frame.
        await _locator<SettingsCubit>().load();
      } on Object catch (error, stackTrace) {
        _log.warning('Could not load the settings', error, stackTrace);
      }
      _router = _locator<GoRouter>();
      _generation++;
      _phase = RuntimePhase.running;
      final route = _pendingRoute;
      if (route != null) {
        _pendingRoute = null;
        _router!.go(route);
      }
      notifyListeners();
    } on DatabaseSecurityException catch (error) {
      _failureMessage = error.message;
      _phase = RuntimePhase.failed;
      notifyListeners();
      rethrow;
    } on Object {
      _phase = RuntimePhase.failed;
      notifyListeners();
      rethrow;
    }
  }

  Future<FileDataWiper> _wiper() async => FileDataWiper(
    documents: await _documents(),
    databaseFileName: '${AppConstants.databaseName}.sqlite',
  );

  @override
  Future<void> deleteAllData() async {
    if (_phase != RuntimePhase.running) {
      return;
    }
    _erasing = true;
    try {
      await shutDown();
      try {
        // Reminders about the old data must not appear later.
        await notifier?.cancelAll();
      } on Object catch (error, stackTrace) {
        _log.warning('Could not cancel notifications', error, stackTrace);
      }
      try {
        await (await _wiper()).wipe();
      } on Object catch (error, stackTrace) {
        _log.severe('Could not delete the data', error, stackTrace);
        _notice = const RestoreNotice(
          succeeded: false,
          message:
              'Your data could not be deleted and was left as it was. '
              'Restart the app and try again.',
        );
      }
      await start();
    } finally {
      _erasing = false;
    }
  }

  /// Closes the database cleanly, for example before the updater takes over.
  Future<void> closeDatabase() async {
    try {
      await _locator<AppDatabase>().close().timeout(const Duration(seconds: 5));
    } on Object catch (error, stackTrace) {
      _log.warning('Could not close the database', error, stackTrace);
    }
  }

  @override
  Future<void> reportRestoreResult() async {
    if (_phase != RuntimePhase.running) {
      return;
    }
    try {
      final notice = await _locator<ReconcileRestoreJournal>()();
      if (notice != null) {
        _notice = notice;
        // The host shows the pending notice when it rebuilds.
        notifyListeners();
      }
    } on Object catch (error, stackTrace) {
      // Not fatal: the journal stays and the next launch reports it.
      _log.warning('Could not report the restore result', error, stackTrace);
    }
  }

  @override
  Future<void> shutDown() async {
    _phase = RuntimePhase.restarting;
    _router = null;
    notifyListeners();
    // Let the framework drop every widget that still talks to the database.
    try {
      await WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(seconds: 2),
      );
    } on Object {
      // No frame in the background; the UI is replaced when it resumes.
    }
    await resetDependencies(locator: _locator);
  }
}

/// An unlocked database plus the check to run once it is open.
final class DatabaseOpening {
  /// Creates the result.
  const DatabaseOpening({
    required this.session,
    required this.assertEncryptedOnDisk,
    this.safety,
  });

  /// Protects the data across a schema upgrade.
  final MigrationSafety? safety;

  /// Where the database lives and its key.
  final DatabaseSession session;

  /// Throws if the file on disk turns out not to be encrypted.
  final Future<void> Function() assertEncryptedOnDisk;
}

Future<DatabaseOpening> _openSecureDatabase() async {
  final documents = await getApplicationDocumentsDirectory();
  final opener = EncryptedDatabaseOpener(
    // Same file as before encryption existed, so existing data is found.
    path: p.join(documents.path, '${AppConstants.databaseName}.sqlite'),
    keys: const SecretKeyManager(SecureStorageSecretStore()),
    gateway: const Sqlite3SqlcipherGateway(),
  );
  final session = await opener.open();
  return DatabaseOpening(
    session: session,
    assertEncryptedOnDisk: opener.assertEncryptedOnDisk,
    safety: MigrationSafety(
      path: session.path,
      targetVersion: AppDatabase.currentSchemaVersion,
      readVersion: () => readSchemaVersion(session.path, session.key),
    ),
  );
}
