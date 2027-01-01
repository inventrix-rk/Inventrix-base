import 'canonical_json.dart';
import 'license.dart';
import 'policy.dart';
import 'release.dart';
import 'signing.dart';
import 'version.dart';

/// Release channels.
const Set<String> releaseChannels = {'stable', 'beta'};

final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _fileName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,199}$');

/// Only an asset of a GitHub release, named like the signed file.
bool _isReleaseAsset(String address, String fileName) {
  final uri = Uri.tryParse(address);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'github.com' ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    return false;
  }
  // owner / repository / releases / download / tag / file
  final s = uri.pathSegments;
  return s.length == 6 &&
      s[2] == 'releases' &&
      s[3] == 'download' &&
      s[5] == fileName;
}

/// Verifies a release manifest and every value the update logic relies on.
Future<ReleaseManifest> openCheckedRelease(
  KeyRing ring,
  String envelope,
  LicensePlatform platform,
  String channel,
) async {
  final m = await openReleaseManifest(ring, envelope, platform);
  final url = m.downloadUrl;
  if (m.channel != channel ||
      !releaseChannels.contains(m.channel) ||
      m.releaseId.isEmpty ||
      m.buildNumber < 1 ||
      m.sizeBytes < 1 ||
      !_sha256.hasMatch(m.sha256) ||
      !_fileName.hasMatch(m.fileName) ||
      compareVersions(m.minimumSupportedVersion, m.version) > 0 ||
      (url != null && !_isReleaseAsset(url, m.fileName))) {
    throw const LicenseFormatException('The release has invalid values.');
  }
  return m;
}

/// Verifies an update policy and that its versions are consistent.
Future<UpdatePolicy> openCheckedPolicy(
  KeyRing ring,
  String envelope,
  LicensePlatform platform,
  String channel,
) async {
  final p = await openUpdatePolicy(ring, envelope, platform);
  if (p.channel != channel ||
      compareVersions(p.minimumSupportedVersion, p.recommendedVersion) > 0 ||
      compareVersions(p.recommendedVersion, p.latestVersion) > 0) {
    throw const LicenseFormatException('The policy has invalid values.');
  }
  return p;
}

/// What the verified releases mean for this installation.
final class UpdateStatus {
  const UpdateStatus({
    this.latest,
    this.available,
    this.minimumSupportedVersion,
    this.recommendedVersion,
    this.belowMinimum = false,
    this.required = false,
  });

  /// Newest release newer than the installed one, entitled or not.
  final ReleaseManifest? latest;

  /// Newest newer release the customer's support covers; the only one that
  /// may be offered for installation.
  final ReleaseManifest? available;

  final String? minimumSupportedVersion;
  final String? recommendedVersion;

  /// The installed version is below the signed minimum.
  final bool belowMinimum;

  /// The customer is entitled to an update that must be installed. Never set
  /// for someone whose support does not cover a release meeting the minimum.
  final bool required;

  /// A newer version exists that support does not cover.
  bool get newerNeedsSupport =>
      latest != null &&
      (available == null || available!.releaseId != latest!.releaseId);
}

/// Evaluates verified records. [releases] and [policies] must already be
/// verified and limited to this platform and the followed channels.
UpdateStatus evaluateUpdate({
  required Iterable<ReleaseManifest> releases,
  required Iterable<UpdatePolicy> policies,
  required String installedVersion,
  required int installedBuild,
  required License? license,
}) {
  int order(ReleaseManifest a, ReleaseManifest b) {
    final c = compareVersions(a.version, b.version);
    return c != 0 ? c : a.buildNumber.compareTo(b.buildNumber);
  }

  final sorted = releases.toList()..sort(order);
  final newer = sorted.where((r) {
    final c = compareVersions(r.version, installedVersion);
    return c > 0 || (c == 0 && r.buildNumber > installedBuild);
  }).toList();
  final covered = license == null
      ? const <ReleaseManifest>[]
      : newer.where((r) => r.isCoveredBy(license)).toList();

  // The newest signed statement decides the minimum version: a policy, or a
  // release published after it.
  UpdatePolicy? policy;
  for (final p in policies) {
    if (policy == null || p.issuedAt.isAfter(policy.issuedAt)) {
      policy = p;
    }
  }
  ReleaseManifest? dated;
  for (final r in sorted) {
    if (dated == null || r.releasedAt.isAfter(dated.releasedAt)) {
      dated = r;
    }
  }
  final usePolicy =
      policy != null &&
      (dated == null || !dated.releasedAt.isAfter(policy.issuedAt));
  final minimum = usePolicy
      ? policy.minimumSupportedVersion
      : dated?.minimumSupportedVersion;
  final enforced = !usePolicy || policy.mandatory;
  final below =
      minimum != null && compareVersions(installedVersion, minimum) < 0;
  final available = covered.isEmpty ? null : covered.last;

  return UpdateStatus(
    latest: newer.isEmpty ? null : newer.last,
    available: available,
    minimumSupportedVersion: minimum,
    recommendedVersion: policy?.recommendedVersion,
    belowMinimum: below,
    required:
        below &&
        enforced &&
        available != null &&
        // Never block someone who has nothing to download.
        available.downloadUrl != null &&
        compareVersions(available.version, minimum) >= 0,
  );
}
