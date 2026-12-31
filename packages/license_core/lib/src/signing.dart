import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'canonical_json.dart';
import 'license.dart';

/// Domain separation: a signature over one document type is never valid for
/// another.
const String licenseContext = 'inventrix-license-v1';
const String releaseContext = 'inventrix-release-v1';
const String policyContext = 'inventrix-policy-v1';

final Ed25519 _ed25519 = Ed25519();

List<int> _message(String context, List<int> payload) => [
  ...utf8.encode('$context\n'),
  ...payload,
];

/// Signs [payload] into the portable envelope. Used by the administrator tool;
/// the app never holds a private key.
Future<String> signEnvelope({
  required Map<String, Object?> payload,
  required String context,
  required String keyId,
  required List<int> privateKeySeed,
}) async {
  final bytes = utf8.encode(canonicalJson(payload));
  final pair = await _ed25519.newKeyPairFromSeed(privateKeySeed);
  final signature = await _ed25519.sign(
    _message(context, bytes),
    keyPair: pair,
  );
  return canonicalJson({
    'key_id': keyId,
    'payload': base64.encode(bytes),
    'signature': base64.encode(signature.bytes),
  });
}

/// The public half of a private seed.
Future<List<int>> publicKeyOf(List<int> privateKeySeed) async {
  final pair = await _ed25519.newKeyPairFromSeed(privateKeySeed);
  return (await pair.extractPublicKey()).bytes;
}

/// Trusted public keys by key ID, so a signing key can be rotated: ship the
/// new public key beside the old one, then start signing with the new one.
final class KeyRing {
  const KeyRing(this.keys);

  /// Parses `id:base64,id2:base64`, the form passed with `--dart-define`.
  factory KeyRing.parse(String spec) {
    final keys = <String, List<int>>{};
    for (final part in spec.split(',').where((p) => p.trim().isNotEmpty)) {
      final i = part.indexOf(':');
      if (i < 1) {
        throw const LicenseFormatException('Malformed public key list.');
      }
      final key = decodeBase64(part.substring(i + 1).trim(), 'public key');
      if (key.length != 32) {
        throw const LicenseFormatException('A public key must be 32 bytes.');
      }
      keys[part.substring(0, i).trim()] = key;
    }
    return KeyRing(keys);
  }

  final Map<String, List<int>> keys;

  bool get isEmpty => keys.isEmpty;

  /// Returns the payload only if a trusted key signed exactly those bytes.
  Future<Map<String, Object?>> open(String envelope, String context) async {
    if (envelope.length > 64 * 1024) {
      throw const LicenseFormatException('The file is too large.');
    }
    final outer = decodeObject(envelope, 'signed Inventrix file');
    final keyId = field<String>(outer, 'key_id');
    final publicKey = keys[keyId];
    if (publicKey == null) {
      throw const LicenseFormatException(
        'Signed with a key this version does not know. Update Inventrix.',
      );
    }
    final bytes = decodeBase64(field<String>(outer, 'payload'), 'file');
    final signature = decodeBase64(field<String>(outer, 'signature'), 'file');
    final valid =
        signature.length == 64 &&
        await _ed25519.verify(
          _message(context, bytes),
          signature: Signature(
            signature,
            publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
          ),
        );
    if (!valid) {
      throw const LicenseFormatException(
        'The signature is not valid. The file was changed or is not from '
        'RKInventrix.',
      );
    }
    return decodeObject(utf8.decode(bytes), 'signed Inventrix file');
  }

  /// Verifies and parses a licence file.
  Future<License> openLicense(String envelope) async {
    final payload = await open(envelope, licenseContext);
    final license = License.fromJson(payload);
    final keyId = decodeObject(envelope, 'licence')['key_id'];
    if (license.signingKeyId != keyId) {
      throw const LicenseFormatException('Signing key ID does not match.');
    }
    return license;
  }
}
