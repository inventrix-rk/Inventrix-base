import 'dart:io';

import 'package:license_core/license_core.dart';

import 'issuer.dart';
import 'vault.dart';

final _version = RegExp(r'^(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.]+)?$');
final _repository = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');
final _name = RegExp(r'^[A-Za-z0-9._-]+$');

/// Compares `x.y.z[-pre]`; a pre-release comes before its release.
int compareVersions(String a, String b) {
  final x = _version.firstMatch(a);
  final y = _version.firstMatch(b);
  if (x == null || y == null) {
    throw const AdminException('Versions must look like 1.2.3.');
  }
  for (var i = 1; i <= 3; i++) {
    final c = int.parse(x[i]!).compareTo(int.parse(y[i]!));
    if (c != 0) {
      return c;
    }
  }
  if ((x[4] == null) != (y[4] == null)) {
    return x[4] == null ? 1 : -1;
  }
  return (x[4] ?? '').compareTo(y[4] ?? '');
}

Map<String, Object?> _open(String text, String format) {
  final json = decodeObject(text, 'job');
  if (json['format'] != format || json['version_of_format'] != 1) {
    throw const AdminException('This is not a supported job.');
  }
  if (json['application_id'] != inventrixApplicationId) {
    throw const AdminException('The job is for another application.');
  }
  return json;
}

LicensePlatform _platform(Map<String, Object?> json) =>
    LicensePlatform.values.asNameMap()[json['platform']] ??
    (throw const AdminException('Unknown platform.'));

/// A release to sign, exported by the admin panel. Size and checksum are never
/// taken from the job: they are measured from the package itself.
final class ReleaseJob {
  const ReleaseJob._({
    required this.releaseId,
    required this.platform,
    required this.channel,
    required this.version,
    required this.buildNumber,
    required this.tag,
    required this.repository,
    required this.fileName,
    required this.minimumSupportedVersion,
    required this.notes,
  });

  factory ReleaseJob.parse(String text) {
    final json = _open(text, 'inventrix-release-job');
    final job = ReleaseJob._(
      releaseId: field<String>(json, 'release_id'),
      platform: _platform(json),
      channel: field<String>(json, 'channel'),
      version: field<String>(json, 'version'),
      buildNumber: field<int>(json, 'build_number'),
      tag: field<String>(json, 'tag'),
      repository: field<String>(json, 'repository'),
      fileName: field<String>(json, 'file_name'),
      minimumSupportedVersion: field<String>(json, 'minimum_supported_version'),
      notes: field<String>(json, 'notes'),
    );
    final extension = job.platform == LicensePlatform.android
        ? '.apk'
        : '.zip';
    if (!_name.hasMatch(job.releaseId) ||
        !_name.hasMatch(job.tag) ||
        !_name.hasMatch(job.fileName) ||
        !_repository.hasMatch(job.repository) ||
        !job.fileName.endsWith(extension) ||
        !{'stable', 'beta'}.contains(job.channel) ||
        job.buildNumber < 1 ||
        compareVersions(job.minimumSupportedVersion, job.version) > 0) {
      throw const AdminException('The release job has invalid values.');
    }
    return job;
  }

  final String releaseId;
  final LicensePlatform platform;
  final String channel;
  final String version;
  final int buildNumber;
  final String tag;
  final String repository;
  final String fileName;
  final String minimumSupportedVersion;
  final String notes;

  String get downloadUrl =>
      'https://github.com/$repository/releases/download/$tag/$fileName';

  String get summary =>
      'Release ${platform.name} $version (build $buildNumber, $channel)\n'
      'File: $fileName\n'
      'Download: $downloadUrl\n'
      'Minimum supported version: $minimumSupportedVersion';
}

/// Signs a release for the package on disk. A release is signed once: signing
/// again would move its date, which decides who is entitled to it. Running the
/// same job again returns the first manifest.
Future<String> signReleaseJob(
  Issuer issuer,
  ReleaseJob job,
  File package, {
  required String passphrase,
  DateTime Function()? now,
}) async {
  if (package.uri.pathSegments.last != job.fileName) {
    throw AdminException('The package must be named ${job.fileName}.');
  }
  final bytes = package.readAsBytesSync();
  final manifest = ReleaseManifest(
    releaseId: job.releaseId,
    version: job.version,
    platform: job.platform,
    buildNumber: job.buildNumber,
    fileName: job.fileName,
    sizeBytes: bytes.length,
    sha256: sha256Hex(bytes),
    minimumSupportedVersion: job.minimumSupportedVersion,
    releasedAt: (now ?? () => DateTime.now().toUtc())(),
    notes: job.notes,
    channel: job.channel,
    downloadUrl: job.downloadUrl,
  );
  final stored = File(
    '${issuer.vault.directory.path}/releases/${job.releaseId}.json',
  );
  if (stored.existsSync()) {
    final old = stored.readAsStringSync();
    final before = await KeyRing.parse(
      issuer.vault.publicKeys,
    ).open(old, releaseContext);
    final after = manifest.toJson()..['released_at'] = before['released_at'];
    if (canonicalJson(before) != canonicalJson(after)) {
      throw const AdminException(
        'This release was already signed with other contents. Create a new '
        'release in the panel.',
      );
    }
    return old;
  }
  final file = await issuer.signRelease(manifest, passphrase);
  stored.parent.createSync(recursive: true);
  stored.writeAsStringSync(file, flush: true);
  return file;
}

/// A new update policy, exported by the admin panel.
UpdatePolicy parsePolicyJob(String text, DateTime issuedAt) {
  final json = _open(text, 'inventrix-policy-job');
  final policy = UpdatePolicy(
    platform: _platform(json),
    channel: field<String>(json, 'channel'),
    latestVersion: field<String>(json, 'latest_version'),
    recommendedVersion: field<String>(json, 'recommended_version'),
    minimumSupportedVersion: field<String>(json, 'minimum_supported_version'),
    mandatory: field<bool>(json, 'mandatory'),
    releaseId: field<String>(json, 'release_id'),
    issuedAt: issuedAt,
  );
  if (!{'stable', 'beta'}.contains(policy.channel) ||
      compareVersions(
            policy.minimumSupportedVersion,
            policy.recommendedVersion,
          ) >
          0 ||
      compareVersions(policy.recommendedVersion, policy.latestVersion) > 0) {
    throw const AdminException('The policy job has invalid values.');
  }
  return policy;
}

Future<String> signPolicy(
  Issuer issuer,
  UpdatePolicy policy,
  String passphrase,
) async {
  final file = await signEnvelope(
    payload: policy.toJson(),
    context: policyContext,
    keyId: issuer.vault.activeKeyId,
    privateKeySeed: await issuer.vault.privateSeed(passphrase),
  );
  issuer.vault.log('policy_signed', {
    'platform': policy.platform.name,
    'channel': policy.channel,
    'minimum_supported_version': policy.minimumSupportedVersion,
  });
  return file;
}
