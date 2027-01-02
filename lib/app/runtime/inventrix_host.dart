import 'dart:async';

import 'package:inventrix/app/app.dart';
import 'package:inventrix/app/router/route_paths.dart';
import 'package:inventrix/app/runtime/inventrix_runtime.dart';
import 'package:inventrix/app/runtime/startup_failure_app.dart';
import 'package:inventrix/app/theme/app_theme.dart';
import 'package:inventrix/core/constants/app_constants.dart';
import 'package:inventrix/features/updates/presentation/bloc/update_cubit.dart';
import 'package:material_ui/material_ui.dart';

/// Root widget: shows the app, a neutral "working" screen while a restore
/// replaces the data, or the start-up failure screen.
class InventrixHost extends StatefulWidget {
  /// Creates the host.
  const InventrixHost({required this.runtime, super.key});

  /// Source of truth for what to show.
  final InventrixRuntime runtime;

  @override
  State<InventrixHost> createState() => _InventrixHostState();
}

class _InventrixHostState extends State<InventrixHost> {
  final GlobalKey<ScaffoldMessengerState> _messenger =
      GlobalKey<ScaffoldMessengerState>();

  StreamSubscription<void>? _updates;

  StreamSubscription<UpdateViewState>? _installs;
  bool _installReported = false;

  int? _syncedGeneration;

  /// Brings reminders up to date after a start or restore. Later changes of
  /// licence, updates and backups are picked up by the centre itself.
  void _startNotifications() {
    final runtime = widget.runtime;
    final center = runtime.notifications;
    if (center == null || _syncedGeneration == runtime.generation) {
      return;
    }
    _syncedGeneration = runtime.generation;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await center.sync();
      await center.askPermissionOnce();
    });
  }

  /// Says once how an installation from before the restart ended.
  void _showInstallResult(UpdateViewState? state) {
    final text = state?.notice;
    final messenger = _messenger.currentState;
    if (text == null || messenger == null || _installReported) {
      return;
    }
    _installReported = true;
    unawaited(
      widget.runtime.notifications?.recordSystem(
        key: 'install:${AppConstants.buildNumber}:$text',
        title: 'App update',
        message: text,
      ),
    );
    messenger.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 10)),
    );
  }

  @override
  void initState() {
    super.initState();
    final screen = widget.runtime.updateScreen;
    _installs = screen?.stream.listen(_showInstallResult);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _showInstallResult(screen?.state),
    );
    _updates = widget.runtime.updates?.changes.listen(
      (_) => unawaited(_announceUpdate()),
    );
  }

  @override
  void dispose() {
    unawaited(_updates?.cancel());
    unawaited(_installs?.cancel());
    super.dispose();
  }

  /// Mentions a newly available release once. Installing is always the
  /// user's choice.
  Future<void> _announceUpdate() async {
    if (widget.runtime.phase != RuntimePhase.running) {
      return;
    }
    final service = widget.runtime.updates!;
    if (!await service.claimAnnouncement() || !mounted) {
      return;
    }
    final release = service.status.available;
    if (release == null) {
      return;
    }
    _messenger.currentState?.showSnackBar(
      SnackBar(
        content: Text('Version ${release.version} is available.'),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: 'View',
          onPressed: () => widget.runtime.router?.go(RoutePaths.update),
        ),
      ),
    );
  }

  void _showPendingNotice() {
    final notice = widget.runtime.takeNotice();
    if (notice == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _messenger.currentState?.showSnackBar(
        SnackBar(
          content: Text(notice.message),
          duration: const Duration(seconds: 8),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        final runtime = widget.runtime;
        switch (runtime.phase) {
          case RuntimePhase.running:
            _showPendingNotice();
            _startNotifications();
            return InventrixApp(
              key: ValueKey(runtime.generation),
              router: runtime.router!,
              settings: runtime.settings,
              scaffoldMessengerKey: _messenger,
            );
          case RuntimePhase.failed:
            return StartupFailureApp(message: runtime.failureMessage);
          case RuntimePhase.starting:
          case RuntimePhase.restarting:
            final busy = runtime.erasing
                ? 'Deleting your data… please wait.'
                : 'Applying backup… please wait.';
            return MaterialApp(
              title: AppConstants.appName,
              debugShowCheckedModeBanner: false,
              theme: AppTheme.light(),
              darkTheme: AppTheme.dark(),
              home: Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text(busy),
                    ],
                  ),
                ),
              ),
            );
        }
      },
    );
  }
}
