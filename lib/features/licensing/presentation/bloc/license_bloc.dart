import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';
import 'package:license_core/license_core.dart';

/// Events of the licence screen.
sealed class LicenseEvent {
  const LicenseEvent();
}

/// The licence changed or the screen opened.
final class LicenseStatusRefreshed extends LicenseEvent {
  /// Creates the event.
  const LicenseStatusRefreshed();
}

/// A licence file was picked.
final class LicenseFileImported extends LicenseEvent {
  /// Creates the event.
  const LicenseFileImported(this.path);

  /// The picked file.
  final String path;
}

/// An update manifest was picked.
final class UpdateManifestImported extends LicenseEvent {
  /// Creates the event.
  const UpdateManifestImported(this.path);

  /// The picked file.
  final String path;
}

/// The downloaded package was picked for verification.
final class UpdatePackagePicked extends LicenseEvent {
  /// Creates the event.
  const UpdatePackagePicked(this.path);

  /// The picked file.
  final String path;
}

/// State of the licence screen.
final class LicenseScreenState {
  /// Creates a state.
  const LicenseScreenState({
    required this.evaluation,
    this.release,
    this.message,
    this.busy = false,
  });

  /// Current licence status.
  final LicenseEvaluation evaluation;

  /// Verified update manifest, if one was opened.
  final ReleaseManifest? release;

  /// Outcome of the last action.
  final String? message;

  /// Whether an action is running.
  final bool busy;
}

/// Activation and update verification.
final class LicenseBloc extends Bloc<LicenseEvent, LicenseScreenState> {
  /// Creates the bloc.
  LicenseBloc(this.service)
    : super(LicenseScreenState(evaluation: service.current)) {
    on<LicenseStatusRefreshed>(
      (event, emit) => emit(
        LicenseScreenState(
          evaluation: service.current,
          release: state.release,
          message: state.message,
        ),
      ),
    );
    on<LicenseFileImported>(
      (event, emit) => _run(emit, () async {
        await service.activate(await _text(event.path));
        return 'Licence activated.';
      }),
    );
    on<UpdateManifestImported>(
      (event, emit) => _run(emit, () async {
        _release = await service.openRelease(await _text(event.path));
        return service.isEntitledTo(_release!)
            ? 'Update ${_release!.version} is included. Now select the '
                  'downloaded file to verify it.'
            : 'Update ${_release!.version} needs support and updates. Your '
                  'installed version keeps working.';
      }),
    );
    on<UpdatePackagePicked>(
      (event, emit) => _run(emit, () async {
        final release = _release;
        if (release == null || !service.isEntitledTo(release)) {
          throw const LicenseFormatException('Open an included update first.');
        }
        final file = File(event.path);
        final digest = await sha256.bind(file.openRead()).first;
        if (await file.length() != release.sizeBytes ||
            digest.toString() != release.sha256) {
          throw const LicenseFormatException(
            'Do not install this file: it does not match the signed release.',
          );
        }
        return 'Verified. Back up your data, then open the file to install.';
      }),
    );
    _subscription = service.changes.listen(
      (_) => add(const LicenseStatusRefreshed()),
    );
  }

  /// The licence service.
  final LicenseService service;

  late final StreamSubscription<void> _subscription;
  ReleaseManifest? _release;

  Future<String> _text(String path) async {
    final file = File(path);
    if (await file.length() > 64 * 1024) {
      throw const LicenseFormatException('The file is too large.');
    }
    return utf8.decode(await file.readAsBytes(), allowMalformed: true);
  }

  Future<void> _run(
    Emitter<LicenseScreenState> emit,
    Future<String> Function() action,
  ) async {
    emit(
      LicenseScreenState(
        evaluation: service.current,
        release: _release,
        busy: true,
      ),
    );
    String message;
    try {
      message = await action();
    } on LicenseFormatException catch (error) {
      message = error.message;
    } on Object {
      message = 'The file could not be read.';
    }
    emit(
      LicenseScreenState(
        evaluation: service.current,
        release: _release,
        message: message,
      ),
    );
  }

  @override
  Future<void> close() async {
    await _subscription.cancel();
    return super.close();
  }
}
