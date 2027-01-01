import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:inventrix/app/runtime/create_license_service.dart';
import 'package:inventrix/app/runtime/create_update_service.dart';
import 'package:inventrix/app/runtime/inventrix_host.dart';
import 'package:inventrix/app/runtime/inventrix_runtime.dart';
import 'package:inventrix/app/runtime/startup_failure_app.dart';
import 'package:inventrix/core/logging/app_logger.dart';
import 'package:inventrix/features/notifications/data/plugin_local_notifier.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

export 'package:inventrix/app/runtime/startup_failure_app.dart';

/// Initializes logging, error handling, dependencies and the database, then
/// starts the app. If initialization fails, a recovery screen is shown and
/// no data is deleted or reset.
///
/// The service graph is owned by [InventrixRuntime] so that restoring a
/// backup can stop it, swap the database files and start it again.
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppLogger.init();
  final log = Logger('bootstrap');

  FlutterError.onError = (details) {
    log.severe('Flutter framework error', details.exception, details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    log.severe('Uncaught error', error, stackTrace);
    return true;
  };

  InventrixRuntime? runtime;
  try {
    final license = createLicenseService();
    final updates = createUpdates(
      license,
      closeApp: () async {
        await runtime?.closeDatabase();
        exit(0);
      },
    );
    // Reminders belong to licensed platforms; nothing is pushed.
    final notifier = license == null
        ? null
        : PluginLocalNotifier(onOpen: (route) => runtime?.openRoute(route));
    runtime = InventrixRuntime(
      license: license,
      updates: updates?.service,
      updateScreen: updates?.screen,
      notifier: notifier,
    );
    if (license != null) {
      // Keep the status and the last-seen time current while running.
      AppLifecycleListener(onResume: () => unawaited(license.refresh()));
      Timer.periodic(
        const Duration(minutes: 15),
        (_) => unawaited(license.refresh()),
      );
    }
    await runtime.start();
    runApp(InventrixHost(runtime: runtime));
    // After the app is on screen: nothing local depends on this.
    unawaited(updates?.screen.reportPreviousInstall());
    unawaited(updates?.service.refresh());
    // Also follows a notification that started the app.
    unawaited(
      notifier?.initialize().catchError(
        (Object error) => log.warning('Notifications unavailable', error),
      ),
    );
  } on Object catch (error, stackTrace) {
    log.severe('Startup failed', error, stackTrace);
    runApp(StartupFailureApp(message: runtime?.failureMessage));
  }
}
