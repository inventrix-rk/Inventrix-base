import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// DER prefix of an uncompressed P-256 SubjectPublicKeyInfo.
const List<int> p256SpkiPrefix = [
  0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, //
  0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03,
  0x42, 0x00,
];

BigInt _number(List<int> bytes) =>
    bytes.fold(BigInt.zero, (value, byte) => (value << 8) | BigInt.from(byte));

/// Verifies the ECDSA P-256 / SHA-256 signature (raw r||s) a device put on its
/// activation request. Public data only.
bool verifyDeviceSignature({
  required List<int> spki,
  required List<int> data,
  required List<int> signature,
}) {
  if (spki.length != p256SpkiPrefix.length + 65 || signature.length != 64) {
    return false;
  }
  for (var i = 0; i < p256SpkiPrefix.length; i++) {
    if (spki[i] != p256SpkiPrefix[i]) {
      return false;
    }
  }
  try {
    final domain = ECDomainParameters('prime256v1');
    final point = domain.curve.decodePoint(spki.sublist(p256SpkiPrefix.length));
    final verifier = ECDSASigner(
      SHA256Digest(),
    )..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, domain)));
    return verifier.verifySignature(
      Uint8List.fromList(data),
      ECSignature(
        _number(signature.sublist(0, 32)),
        _number(signature.sublist(32)),
      ),
    );
  } on Object {
    return false;
  }
}
