import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:inventrix/core/constants/app_constants.dart';
import 'package:inventrix/core/firebase/firebase_bootstrap.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';
import 'package:inventrix/features/updates/data/android_update_installer.dart';
import 'package:inventrix/features/updates/data/file_update_cache.dart';
import 'package:inventrix/features/updates/data/firestore_rest_source.dart';
import 'package:inventrix/features/updates/data/firestore_sdk_source.dart';
import 'package:inventrix/features/updates/data/http_package_downloader.dart';
import 'package:inventrix/features/updates/data/windows_update_installer.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:inventrix/features/updates/presentation/bloc/update_cubit.dart';
import 'package:license_core/license_core.dart';
import 'package:path_provider/path_provider.dart';

const String _publicKeys = String.fromEnvironment('INVENTRIX_PUBLIC_KEYS');

/// Private folder for downloaded packages and the updater.
Future<Directory> _updateFolder() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}updates')
      .create(recursive: true);
}

/// The production update parts, or `null` where the app is not licensed.
/// [closeApp] ends the process so the Windows updater can replace it.
({UpdateService service, UpdateCubit screen})? createUpdates(
  LicenseService? license, {
  required Future<void> Function() closeApp,
}) {
  if (license == null || kIsWeb) {
    return null;
  }
  final windows = defaultTargetPlatform == TargetPlatform.windows;
  final service = UpdateService(
    source: windows
        ? FirestoreRestSource(
            settings: () {
              final options = configuredFirebaseOptions();
              if (options == null) {
                throw UnsupportedError('Firebase is not configured.');
              }
              return (projectId: options.projectId, apiKey: options.apiKey);
            },
          )
        : FirestoreSdkSource(
            ready: ensureFirebase,
            configured: () => configuredFirebaseOptions() != null,
          ),
    cache: const FileUpdateCache(getApplicationSupportDirectory),
    keys: KeyRing.parse(_publicKeys),
    platform: windows ? LicensePlatform.windows : LicensePlatform.android,
    license: () => license.current.license,
    installedVersion: AppConstants.appVersion,
    installedBuild: AppConstants.buildNumber,
    channel: AppConstants.releaseChannel,
  );
  return (
    service: service,
    screen: UpdateCubit(
      service: service,
      downloader: HttpPackageDownloader(directory: _updateFolder),
      installer: windows
          ? WindowsUpdateInstaller(directory: _updateFolder, closeApp: closeApp)
          : AndroidUpdateInstaller(),
      pending: const FileUpdateCache(
        getApplicationSupportDirectory,
        name: 'pending-update.json',
      ),
      installedVersion: AppConstants.appVersion,
      installedBuild: AppConstants.buildNumber,
    ),
  );
}
