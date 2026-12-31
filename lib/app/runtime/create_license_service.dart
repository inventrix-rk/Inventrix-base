import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:inventrix/features/licensing/data/native_device_identity.dart';
import 'package:inventrix/features/licensing/data/protected_license_state_store.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';
import 'package:license_core/license_core.dart';

/// Public verification keys, `keyId:base64[,keyId:base64]`, given at build
/// time: `--dart-define=INVENTRIX_PUBLIC_KEYS=...`. Without them no licence
/// can be verified and the app stays unlicensed.
const String _publicKeys = String.fromEnvironment('INVENTRIX_PUBLIC_KEYS');

/// The production licence service, or `null` on platforms this release does
/// not license (only Android and Windows are sold).
LicenseService? createLicenseService() {
  final platform = switch (defaultTargetPlatform) {
    TargetPlatform.android => LicensePlatform.android,
    TargetPlatform.windows => LicensePlatform.windows,
    _ => null,
  };
  if (platform == null || kIsWeb) {
    return null;
  }
  const native = NativeDeviceIdentityProvider();
  return LicenseService(
    devices: native,
    store: const ProtectedLicenseStateStore(native),
    keys: KeyRing.parse(_publicKeys),
    platform: platform,
  );
}
