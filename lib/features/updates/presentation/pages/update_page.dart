import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:inventrix/app/router/route_paths.dart';
import 'package:inventrix/core/constants/app_constants.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:inventrix/features/updates/presentation/bloc/update_cubit.dart';
import 'package:license_core/license_core.dart';
import 'package:material_ui/material_ui.dart';

String _date(DateTime value) {
  final d = value.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _size(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Available update, its download and installation. Also the screen shown
/// while an update is required; data stays reachable from it.
class UpdatePage extends StatelessWidget {
  /// Creates the page.
  const UpdatePage({required this.cubit, super.key});

  /// The app-wide update controller.
  final UpdateCubit cubit;

  Future<void> _confirmInstall(
    BuildContext context,
    ReleaseManifest release,
  ) async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('Install version ${release.version}?'),
        content: const Text(
          'Finish any open bill first. The app will close while the update is '
          'installed. We recommend making a backup before you continue.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Install'),
          ),
        ],
      ),
    );
    if (agreed ?? false) {
      await cubit.install();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Updates')),
      body: BlocBuilder<UpdateCubit, UpdateViewState>(
        bloc: cubit,
        builder: (context, state) {
          final status = state.status;
          final release = status.available;
          final theme = Theme.of(context).textTheme;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (status.required)
                Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'This version is no longer supported. Install the update '
                      'to continue. Your data is safe, and you can still back '
                      'it up or export it.',
                      style: theme.titleMedium,
                    ),
                  ),
                ),
              if (state.notice != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(state.notice!),
                  ),
                ),
              Text('Installed version ${AppConstants.appVersion}'),
              Text(switch (state.check) {
                UpdateCheck.notChecked => 'Not checked yet.',
                UpdateCheck.current => 'The release list is up to date.',
                UpdateCheck.failed =>
                  'Could not check just now. The app works as usual.',
                UpdateCheck.notConfigured =>
                  'Online update checks are not set up in this build.',
              }),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: state.busy || state.checking ? null : cubit.checkNow,
                child: Text(state.checking ? 'Checking…' : 'Check for updates'),
              ),
              const Divider(height: 32),
              if (release == null && status.latest == null)
                const Text('There is no newer version.'),
              if (release != null) ...[
                Text('Version ${release.version}', style: theme.titleLarge),
                Text(
                  'Released ${_date(release.releasedAt)}, '
                  '${_size(release.sizeBytes)}',
                ),
                const SizedBox(height: 8),
                SelectableText(release.notes),
                const SizedBox(height: 16),
                ..._steps(context, state, release),
              ],
              if (status.newerNeedsSupport) ...[
                const SizedBox(height: 16),
                Text(
                  'Version ${status.latest!.version} was released after your '
                  'support period. Renew support to get it. Your current '
                  'version keeps working.',
                ),
                TextButton(
                  onPressed: () => context.go(RoutePaths.license),
                  child: const Text('Licence and support'),
                ),
              ],
              const Divider(height: 32),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => context.go(RoutePaths.backup),
                    child: const Text('Back up data'),
                  ),
                  OutlinedButton(
                    onPressed: () => context.go(RoutePaths.data),
                    child: const Text('Export data'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _steps(
    BuildContext context,
    UpdateViewState state,
    ReleaseManifest release,
  ) {
    if (release.downloadUrl == null) {
      return const [
        Text('Download this version from the RKInventrix website.'),
      ];
    }
    final fraction = state.total == 0 ? 0.0 : state.received / state.total;
    return [
      if (state.message != null)
        Text(
          state.message!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ...switch (state.stage) {
        UpdateStage.idle || UpdateStage.failed => [
          FilledButton(
            onPressed: cubit.download,
            child: const Text('Download update'),
          ),
        ],
        UpdateStage.downloading => [
          LinearProgressIndicator(value: fraction),
          Text('Downloading ${(fraction * 100).floor()}%'),
          TextButton(onPressed: cubit.cancel, child: const Text('Cancel')),
        ],
        UpdateStage.verifying => const [
          LinearProgressIndicator(),
          Text('Checking the file…'),
        ],
        UpdateStage.ready => [
          const Text('Downloaded and verified.'),
          FilledButton(
            onPressed: () => _confirmInstall(context, release),
            child: const Text('Install'),
          ),
        ],
        UpdateStage.needsPermission => [
          const Text(
            'Android needs your permission to install updates from Inventrix. '
            'Allow it, come back and press Install.',
          ),
          FilledButton(
            onPressed: cubit.openPermissionSettings,
            child: const Text('Open settings'),
          ),
        ],
        UpdateStage.installing => const [
          LinearProgressIndicator(),
          Text('Waiting for the installer…'),
        ],
      },
    ];
  }
}
