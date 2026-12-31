import 'canonical_json.dart';
import 'license.dart';
import 'signing.dart';

/// A published package, described by a signed manifest.
final class ReleaseManifest {
  const ReleaseManifest({
    required this.releaseId,
    required this.version,
    required this.platform,
    required this.buildNumber,
    required this.fileName,
    required this.sizeBytes,
    required this.sha256,
    required this.minimumSupportedVersion,
    required this.releasedAt,
    required this.notes,
    required this.channel,
    this.downloadUrl,
    this.applicationId = inventrixApplicationId,
  });

  factory ReleaseManifest.fromJson(Map<String, Object?> json) =>
      ReleaseManifest(
        releaseId: field<String>(json, 'release_id'),
        applicationId: field<String>(json, 'application_id'),
        version: field<String>(json, 'version'),
        platform:
            LicensePlatform.values.asNameMap()[json['platform']] ??
            (throw const LicenseFormatException('Unknown platform.')),
        buildNumber: field<int>(json, 'build_number'),
        fileName: field<String>(json, 'file_name'),
        sizeBytes: field<int>(json, 'size_bytes'),
        sha256: field<String>(json, 'sha256'),
        minimumSupportedVersion: field<String>(
          json,
          'minimum_supported_version',
        ),
        releasedAt:
            parseUtc(json['released_at'], 'released_at') ??
            (throw const LicenseFormatException('Missing release date.')),
        notes: field<String>(json, 'notes'),
        channel: field<String>(json, 'channel'),
        downloadUrl: json['download_url'] as String?,
      );

  final String releaseId;
  final String applicationId;
  final String version;
  final LicensePlatform platform;
  final int buildNumber;
  final String fileName;
  final int sizeBytes;
  final String sha256;
  final String minimumSupportedVersion;
  final DateTime releasedAt;
  final String notes;
  final String channel;

  /// The GitHub release asset. Absent in manifests signed before it existed.
  final String? downloadUrl;

  Map<String, Object?> toJson() => {
    'release_id': releaseId,
    'application_id': applicationId,
    'version': version,
    'platform': platform.name,
    'build_number': buildNumber,
    'file_name': fileName,
    'size_bytes': sizeBytes,
    'sha256': sha256,
    'minimum_supported_version': minimumSupportedVersion,
    'released_at': formatUtc(releasedAt),
    'notes': notes,
    'channel': channel,
    'download_url': ?downloadUrl,
  };

  /// A release is covered when it was published before support ended. The
  /// installed version keeps working either way.
  bool isCoveredBy(License license) =>
      license.supportEnd != null && releasedAt.isBefore(license.supportEnd!);
}

/// Verifies a manifest file and that it is meant for this platform.
Future<ReleaseManifest> openReleaseManifest(
  KeyRing ring,
  String envelope,
  LicensePlatform platform,
) async {
  final manifest = ReleaseManifest.fromJson(
    await ring.open(envelope, releaseContext),
  );
  if (manifest.applicationId != inventrixApplicationId ||
      manifest.platform != platform) {
    throw const LicenseFormatException(
      'This update is for a different application or platform.',
    );
  }
  return manifest;
}
