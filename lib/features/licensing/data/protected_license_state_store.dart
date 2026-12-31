import 'dart:convert';
import 'dart:io';

import 'package:inventrix/features/licensing/data/native_device_identity.dart';
import 'package:inventrix/features/licensing/domain/repositories/licensing_ports.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Keeps the licence state in one platform-encrypted file, outside the folder
/// that holds the database.
final class ProtectedLicenseStateStore implements LicenseStateStore {
  /// Creates the store.
  const ProtectedLicenseStateStore(this._native);

  final NativeDeviceIdentityProvider _native;

  Future<File> _file() async => File(
    p.join((await getApplicationSupportDirectory()).path, 'license.bin'),
  );

  @override
  Future<String?> read() async {
    final file = await _file();
    if (!file.existsSync()) {
      return null;
    }
    return utf8.decode(await _native.unprotect(await file.readAsBytes()));
  }

  @override
  Future<void> write(String text) async {
    final file = await _file();
    final next = File('${file.path}.tmp');
    await next.writeAsBytes(
      await _native.protect(utf8.encode(text)),
      flush: true,
    );
    await next.rename(file.path);
  }
}
