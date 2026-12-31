import 'canonical_json.dart';
import 'license.dart';
import 'signing.dart';

/// The signed update policy of one platform and channel. It changes the minimum
/// supported version without re-signing, and re-dating, a release.
final class UpdatePolicy {
  const UpdatePolicy({
    required this.platform,
    required this.channel,
    required this.latestVersion,
    required this.recommendedVersion,
    required this.minimumSupportedVersion,
    required this.mandatory,
    required this.releaseId,
    required this.issuedAt,
    this.applicationId = inventrixApplicationId,
  });

  factory UpdatePolicy.fromJson(Map<String, Object?> json) => UpdatePolicy(
    applicationId: field<String>(json, 'application_id'),
    platform:
        LicensePlatform.values.asNameMap()[json['platform']] ??
        (throw const LicenseFormatException('Unknown platform.')),
    channel: field<String>(json, 'channel'),
    latestVersion: field<String>(json, 'latest_version'),
    recommendedVersion: field<String>(json, 'recommended_version'),
    minimumSupportedVersion: field<String>(json, 'minimum_supported_version'),
    mandatory: field<bool>(json, 'mandatory'),
    releaseId: field<String>(json, 'release_id'),
    issuedAt:
        parseUtc(json['issued_at'], 'issued_at') ??
        (throw const LicenseFormatException('Missing issue date.')),
  );

  final String applicationId;
  final LicensePlatform platform;
  final String channel;
  final String latestVersion;
  final String recommendedVersion;
  final String minimumSupportedVersion;

  /// Only ever enforced for customers entitled to the release.
  final bool mandatory;
  final String releaseId;

  /// A client must not accept a policy older than the one it already holds.
  final DateTime issuedAt;

  Map<String, Object?> toJson() => {
    'application_id': applicationId,
    'platform': platform.name,
    'channel': channel,
    'latest_version': latestVersion,
    'recommended_version': recommendedVersion,
    'minimum_supported_version': minimumSupportedVersion,
    'mandatory': mandatory,
    'release_id': releaseId,
    'issued_at': formatUtc(issuedAt),
  };
}

/// Verifies a policy file and that it is meant for this platform.
Future<UpdatePolicy> openUpdatePolicy(
  KeyRing ring,
  String envelope,
  LicensePlatform platform,
) async {
  final policy = UpdatePolicy.fromJson(
    await ring.open(envelope, policyContext),
  );
  if (policy.applicationId != inventrixApplicationId ||
      policy.platform != platform) {
    throw const LicenseFormatException(
      'This policy is for a different application or platform.',
    );
  }
  return policy;
}
