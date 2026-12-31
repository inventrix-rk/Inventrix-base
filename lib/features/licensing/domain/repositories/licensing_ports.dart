import 'dart:typed_data';

/// The device's cryptographic identity as the platform reports it.
final class DeviceIdentity {
  /// Creates an identity.
  const DeviceIdentity({
    required this.publicKey,
    required this.hardwareBacked,
    required this.hardwareHint,
  });

  /// SubjectPublicKeyInfo (DER) of the non-exportable P-256 key.
  final Uint8List publicKey;

  /// Whether the private key lives in secure hardware.
  final bool hardwareBacked;

  /// Installation hint for the administrator; never used to bind a licence.
  final String hardwareHint;
}

/// Android Keystore / Windows CNG.
abstract interface class DeviceIdentityProvider {
  /// The identity, creating the key on first use.
  Future<DeviceIdentity> identity();

  /// Signs [data] with the device key (raw r||s).
  Future<Uint8List> sign(Uint8List data);
}

/// The licence state on disk, encrypted and authenticated by the platform.
abstract interface class LicenseStateStore {
  /// The stored text, `null` if nothing was stored. Throws if it exists but
  /// cannot be opened.
  Future<String?> read();

  /// Replaces the stored text.
  Future<void> write(String text);
}
