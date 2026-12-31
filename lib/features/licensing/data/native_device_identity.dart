import 'package:flutter/services.dart';
import 'package:inventrix/features/licensing/domain/repositories/licensing_ports.dart';

const MethodChannel _channel = MethodChannel('com.rk.inventrix/licensing');

Future<Uint8List> _bytes(String method, Uint8List input) async =>
    (await _channel.invokeMethod<Uint8List>(method, input))!;

/// Android Keystore / Windows CNG through the runner's platform channel.
final class NativeDeviceIdentityProvider implements DeviceIdentityProvider {
  /// Creates the provider.
  const NativeDeviceIdentityProvider();

  @override
  Future<DeviceIdentity> identity() async {
    final map = (await _channel.invokeMapMethod<String, Object?>('identity'))!;
    return DeviceIdentity(
      publicKey: map['publicKey']! as Uint8List,
      hardwareBacked: map['hardwareBacked']! as bool,
      hardwareHint: map['hardwareHint']! as String,
    );
  }

  @override
  Future<Uint8List> sign(Uint8List data) => _bytes('sign', data);

  /// Encrypts with a Keystore key (Android) or DPAPI (Windows).
  Future<Uint8List> protect(Uint8List data) => _bytes('protect', data);

  /// Reverses [protect]; fails on modified or foreign data.
  Future<Uint8List> unprotect(Uint8List data) => _bytes('unprotect', data);
}
