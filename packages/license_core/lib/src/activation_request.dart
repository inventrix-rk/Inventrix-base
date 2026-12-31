import 'dart:convert';

import 'canonical_json.dart';
import 'license.dart';

/// What a customer sends to RKInventrix. Contains public data only.
///
/// The request is signed with the device's own ECDSA P-256 key, which proves
/// the sender holds the private key of the public key being licensed.
final class ActivationRequest {
  const ActivationRequest({
    required this.requestId,
    required this.appVersion,
    required this.platform,
    required this.devicePublicKey,
    required this.hardwareBacked,
    required this.hardwareHint,
    required this.requestedAt,
    required this.requestedPlan,
    required this.customerName,
    required this.customerContact,
    required this.replacesLicenseId,
    this.applicationId = inventrixApplicationId,
  });

  factory ActivationRequest.fromJson(Map<String, Object?> json) {
    final publicKey = decodeBase64(
      field<String>(json, 'device_public_key'),
      'device key',
    );
    if (field<String>(json, 'device_fingerprint') != sha256Hex(publicKey)) {
      throw const LicenseFormatException('Device fingerprint mismatch.');
    }
    return ActivationRequest(
      requestId: field<String>(json, 'request_id'),
      applicationId: field<String>(json, 'application_id'),
      appVersion: field<String>(json, 'app_version'),
      platform:
          LicensePlatform.values.asNameMap()[json['platform']] ??
          (throw const LicenseFormatException('Unknown platform.')),
      devicePublicKey: publicKey,
      hardwareBacked: field<bool>(json, 'hardware_backed'),
      hardwareHint: field<String>(json, 'hardware_hint'),
      requestedAt:
          parseUtc(json['requested_at'], 'requested_at') ??
          (throw const LicenseFormatException('Missing request time.')),
      requestedPlan:
          LicenseType.values.asNameMap()[json['requested_plan']] ??
          (throw const LicenseFormatException('Unknown plan.')),
      customerName: field<String>(json, 'customer_name'),
      customerContact: field<String>(json, 'customer_contact'),
      replacesLicenseId: json['replaces_license_id'] as String?,
    );
  }

  final String requestId;
  final String applicationId;
  final String appVersion;
  final LicensePlatform platform;

  /// X.509 SubjectPublicKeyInfo (DER) of the P-256 device key.
  final List<int> devicePublicKey;
  final bool hardwareBacked;

  /// Hash of an OS installation identifier. Never used to bind a licence; it
  /// only lets the administrator notice a second trial on the same device.
  final String hardwareHint;
  final DateTime requestedAt;
  final LicenseType requestedPlan;
  final String customerName;
  final String customerContact;
  final String? replacesLicenseId;

  String get fingerprint => sha256Hex(devicePublicKey);

  Map<String, Object?> toJson() => {
    'request_id': requestId,
    'application_id': applicationId,
    'app_version': appVersion,
    'platform': platform.name,
    'device_public_key': base64.encode(devicePublicKey),
    'device_fingerprint': fingerprint,
    'hardware_backed': hardwareBacked,
    'hardware_hint': hardwareHint,
    'requested_at': formatUtc(requestedAt),
    'requested_plan': requestedPlan.name,
    'customer_name': customerName,
    'customer_contact': customerContact,
    'replaces_license_id': replacesLicenseId,
  };

  /// The bytes the device key signs.
  List<int> get signedBytes =>
      utf8.encode('inventrix-request-v1\n${canonicalJson(toJson())}');

  /// The request file, given the device signature (raw r||s, 64 bytes).
  String encode(List<int> deviceSignature) => canonicalJson({
    'request': toJson(),
    'device_signature': base64.encode(deviceSignature),
  });

  /// Parses a request file. The caller must still verify [signature].
  static ({ActivationRequest request, List<int> signature}) decode(
    String text,
  ) {
    final outer = decodeObject(text, 'activation request');
    return (
      request: ActivationRequest.fromJson(
        field<Map<String, Object?>>(outer, 'request'),
      ),
      signature: decodeBase64(
        field<String>(outer, 'device_signature'),
        'request signature',
      ),
    );
  }
}
