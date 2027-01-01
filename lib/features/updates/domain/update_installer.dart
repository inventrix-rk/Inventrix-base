import 'package:license_core/license_core.dart';

/// Why a download did not produce a usable package.
enum DownloadProblem {
  /// The connection failed; trying again resumes it.
  network,

  /// The device could not store the file.
  storage,

  /// The file is not the one that was signed.
  mismatch,

  /// The address or file type is not acceptable.
  refused,

  /// The user stopped it.
  cancelled,
}

/// A failed download.
final class DownloadException implements Exception {
  /// Creates the error.
  const DownloadException(this.problem);

  /// What went wrong.
  final DownloadProblem problem;

  @override
  String toString() => 'DownloadException: ${problem.name}';
}

/// Lets the user stop a running download.
final class DownloadCancel {
  /// Whether [cancel] was called.
  bool get cancelled => _cancelled;
  bool _cancelled = false;

  /// Set by the downloader to interrupt the connection.
  void Function()? abort;

  /// Stops the download.
  void cancel() {
    _cancelled = true;
    abort?.call();
  }
}

/// Fetches the package of a verified release.
abstract interface class PackageDownloader {
  /// Returns the path of a file whose size and SHA-256 equal the signed ones.
  /// A file already downloaded is checked again and reused. Throws
  /// [DownloadException].
  Future<String> download(
    ReleaseManifest release, {
    required DownloadCancel cancel,
    required void Function(int received) onProgress,
    required void Function() onVerifying,
  });
}

/// What happened when installation was asked for.
enum InstallStart {
  /// The system installer has the package and asks the user.
  handedOver,

  /// The user must first allow installing from this app.
  needsPermission,

  /// The app is closing so the updater can replace it.
  closing,
}

/// The platform refused the package.
final class InstallException implements Exception {
  /// Creates the error; [message] is shown to the user.
  const InstallException(this.message);

  /// Plain explanation.
  final String message;

  @override
  String toString() => 'InstallException: $message';
}

/// Installs a downloaded package. Never without the user asking.
abstract interface class UpdateInstaller {
  /// Starts installing [packagePath]. Throws [InstallException].
  Future<InstallStart> install(ReleaseManifest release, String packagePath);

  /// Opens the system setting for [InstallStart.needsPermission].
  Future<void> openPermissionSettings();

  /// Failures reported after [install] returned, as plain text.
  Stream<String> get failures;

  /// A failure that happened while the app was closed; cleared when read.
  Future<String?> takeLastFailure();
}
