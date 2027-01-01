import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:inventrix/features/updates/domain/update_installer.dart';
import 'package:inventrix/features/updates/domain/update_ports.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:license_core/license_core.dart';

/// Where the installation of an update stands.
enum UpdateStage {
  /// Nothing is happening.
  idle,

  /// The package is being downloaded.
  downloading,

  /// The package is being checked against the signed manifest.
  verifying,

  /// A verified package waits for the user to start installing.
  ready,

  /// The installer has the package.
  installing,

  /// The system needs a permission first.
  needsPermission,

  /// The last step failed; see the message.
  failed,
}

/// What the update screen shows.
final class UpdateViewState {
  /// Creates a state.
  const UpdateViewState({
    required this.status,
    required this.check,
    this.stage = UpdateStage.idle,
    this.checking = false,
    this.received = 0,
    this.total = 0,
    this.message,
    this.notice,
  });

  /// What the verified releases mean.
  final UpdateStatus status;

  /// Outcome of the last look for releases.
  final UpdateCheck check;

  /// Step of the installation.
  final UpdateStage stage;

  /// A check the user asked for is running.
  final bool checking;

  /// Bytes downloaded so far.
  final int received;

  /// Signed size of the package.
  final int total;

  /// Explanation of a failure.
  final String? message;

  /// Result of an installation started before the app last closed.
  final String? notice;

  /// A download or installation is running.
  bool get busy =>
      stage == UpdateStage.downloading ||
      stage == UpdateStage.verifying ||
      stage == UpdateStage.installing;
}

/// Downloads and installs the update the customer is entitled to, only when
/// asked to. One instance lives for the whole app, so leaving the screen does
/// not stop a download.
final class UpdateCubit extends Cubit<UpdateViewState> {
  /// Creates the cubit.
  UpdateCubit({
    required UpdateService service,
    required PackageDownloader downloader,
    required UpdateInstaller installer,
    required UpdateCache pending,
    required String installedVersion,
    required int installedBuild,
  }) : _service = service,
       _downloader = downloader,
       _installer = installer,
       _pending = pending,
       _installedVersion = installedVersion,
       _installedBuild = installedBuild,
       super(UpdateViewState(status: service.status, check: service.check)) {
    _changes = service.changes.listen((_) => _show(state.stage));
    _failures = installer.failures.listen((message) async {
      await _remember('');
      _show(UpdateStage.failed, message: message);
    });
  }

  final UpdateService _service;
  final PackageDownloader _downloader;
  final UpdateInstaller _installer;
  final UpdateCache _pending;
  final String _installedVersion;
  final int _installedBuild;
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<String> _failures;
  DownloadCancel? _cancel;

  /// The release the downloaded, verified package belongs to.
  String? _readyFor;

  void _show(
    UpdateStage stage, {
    String? message,
    String? notice,
    bool checking = false,
    int received = 0,
    int total = 0,
  }) {
    if (isClosed) {
      return;
    }
    emit(
      UpdateViewState(
        status: _service.status,
        check: _service.check,
        stage: stage,
        checking: checking,
        received: received,
        total: total,
        message: message,
        notice: notice ?? state.notice,
      ),
    );
  }

  /// Tells the user how an installation started earlier ended.
  Future<void> reportPreviousInstall() async {
    try {
      final text = await _pending.read();
      final failure = await _installer.takeLastFailure();
      if (text == null || text.isEmpty) {
        return;
      }
      final json = decodeObject(text, 'pending update');
      final version = json['version']! as String;
      final build = json['build']! as int;
      final compared = compareVersions(_installedVersion, version);
      final done = compared > 0 || (compared == 0 && _installedBuild >= build);
      await _remember('');
      _show(
        state.stage,
        notice: done
            ? 'The app was updated to version $_installedVersion.'
            : 'The update to version $version was not installed. '
                  '${failure ?? 'You can try again.'}',
      );
    } on Object {
      // Only a notice is lost.
    }
  }

  /// Looks for releases because the user asked.
  Future<void> checkNow() async {
    if (state.busy || state.checking) {
      return;
    }
    _show(state.stage, checking: true);
    await _service.refresh();
    _show(state.stage == UpdateStage.failed ? UpdateStage.idle : state.stage);
  }

  /// Downloads and verifies the offered release.
  Future<void> download() async {
    final release = _service.status.available;
    if (state.busy || release == null) {
      return;
    }
    final path = await _fetch(release);
    if (path != null) {
      _readyFor = release.releaseId;
      _show(UpdateStage.ready, total: release.sizeBytes);
    }
  }

  /// Stops a running download; what arrived is kept for later.
  void cancel() => _cancel?.cancel();

  /// Installs the downloaded release. Call only after the user confirmed.
  Future<void> install() async {
    final release = _service.status.available;
    if (state.busy) {
      return;
    }
    if (release == null || release.releaseId != _readyFor) {
      _readyFor = null;
      _show(
        UpdateStage.failed,
        message: 'That release is no longer offered. Download again.',
      );
      return;
    }
    // Checked again immediately before it is used.
    final path = await _fetch(release);
    if (path == null) {
      return;
    }
    _show(UpdateStage.installing);
    try {
      await _remember(
        '{"version":"${release.version}","build":${release.buildNumber}}',
      );
      final started = await _installer.install(release, path);
      if (started == InstallStart.needsPermission) {
        await _remember('');
        _show(UpdateStage.needsPermission);
      }
    } on InstallException catch (error) {
      await _remember('');
      _show(UpdateStage.failed, message: error.message);
    } on Object {
      await _remember('');
      _show(
        UpdateStage.failed,
        message: 'The installer could not be started. Nothing was changed.',
      );
    }
  }

  /// Opens the system setting that allows installing.
  Future<void> openPermissionSettings() async {
    await _installer.openPermissionSettings();
    _show(UpdateStage.ready);
  }

  Future<String?> _fetch(ReleaseManifest release) async {
    final cancel = _cancel = DownloadCancel();
    var shown = -1;
    _show(UpdateStage.downloading, total: release.sizeBytes);
    try {
      return await _downloader.download(
        release,
        cancel: cancel,
        onProgress: (received) {
          final percent = received * 100 ~/ release.sizeBytes;
          if (percent != shown) {
            shown = percent;
            _show(
              UpdateStage.downloading,
              received: received,
              total: release.sizeBytes,
            );
          }
        },
        onVerifying: () => _show(UpdateStage.verifying),
      );
    } on DownloadException catch (error) {
      _readyFor = null;
      if (error.problem == DownloadProblem.cancelled) {
        _show(UpdateStage.idle);
      } else {
        _show(
          UpdateStage.failed,
          message: switch (error.problem) {
            DownloadProblem.network =>
              'The download was interrupted. Try again to continue it.',
            DownloadProblem.storage =>
              'The file could not be saved. Free some space and try again.',
            DownloadProblem.mismatch =>
              'The downloaded file did not match the signed release and was '
                  'deleted.',
            _ => 'This release has no acceptable download address.',
          },
        );
      }
      return null;
    }
  }

  Future<void> _remember(String text) async {
    try {
      await _pending.write(text);
    } on Object {
      // Only the message after the restart is lost.
    }
  }

  @override
  Future<void> close() async {
    await _changes.cancel();
    await _failures.cancel();
    return super.close();
  }
}
