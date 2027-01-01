import 'dart:async';

import 'package:flutter/services.dart';
import 'package:inventrix/features/updates/domain/update_installer.dart';
import 'package:license_core/license_core.dart';

/// Hands a verified APK to Android's package installer. The native side
/// checks the application ID, version code, signing certificate and hash, and
/// Android asks the user before installing.
final class AndroidUpdateInstaller implements UpdateInstaller {
  /// Creates the installer.
  AndroidUpdateInstaller() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'failed') {
        _failures.add(_explain(call.arguments as String?));
      }
    });
  }

  static const MethodChannel _channel = MethodChannel(
    'com.rk.inventrix/installer',
  );

  final StreamController<String> _failures =
      StreamController<String>.broadcast();

  @override
  Stream<String> get failures => _failures.stream;

  @override
  Future<String?> takeLastFailure() async => null;

  @override
  Future<void> openPermissionSettings() =>
      _channel.invokeMethod<void>('openSettings');

  @override
  Future<InstallStart> install(
    ReleaseManifest release,
    String packagePath,
  ) async {
    try {
      if (await _channel.invokeMethod<bool>('canInstall') != true) {
        return InstallStart.needsPermission;
      }
      await _channel.invokeMethod<void>('install', {
        'path': packagePath,
        'sha256': release.sha256,
        'versionCode': release.buildNumber,
      });
      return InstallStart.handedOver;
    } on PlatformException catch (error) {
      throw InstallException(_explain(error.code));
    }
  }

  static String _explain(String? code) => switch (code) {
    'aborted' => 'Installation was cancelled.',
    'storage' => 'There is not enough free space to install the update.',
    'signer' =>
      'The package is signed differently from this app and was refused.',
    'package' || 'version' => 'The package is not an update of this app.',
    'hash' => 'The package changed after it was checked and was refused.',
    'blocked' => 'Android blocked the installation.',
    _ => 'Android could not install the update. Nothing was changed.',
  };
}
