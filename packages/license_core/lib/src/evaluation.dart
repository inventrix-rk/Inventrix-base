import 'license.dart';

/// What the app may do right now.
enum AccessMode {
  /// Everything.
  full,

  /// Read, export and back up; no business changes.
  readOnly,

  /// No usable licence: only licensing, backup and export screens.
  unlicensed,
}

/// Why [AccessMode] is what it is.
enum LicenseProblem {
  none,
  notActivated,
  invalidLicense,
  wrongApplication,
  wrongPlatform,
  wrongDevice,
  notYetValid,
  expired,
  clockRolledBack,
  deviceUnavailable,
}

/// Status of the separate support and update entitlement. Never affects
/// [AccessMode].
enum SupportStatus { none, active, expired }

/// Backward clock movement tolerated before it counts as tampering.
const Duration clockTolerance = Duration(hours: 6);

final class LicenseEvaluation {
  const LicenseEvaluation({
    required this.mode,
    required this.problem,
    required this.support,
    this.license,
    this.remaining,
  });

  const LicenseEvaluation.unlicensed(this.problem)
    : mode = AccessMode.unlicensed,
      support = SupportStatus.none,
      license = null,
      remaining = null;

  final AccessMode mode;
  final LicenseProblem problem;
  final SupportStatus support;
  final License? license;

  /// Time left on the software licence; `null` for lifetime or unlicensed.
  final Duration? remaining;

  bool get canWrite => mode == AccessMode.full;

  /// Whole days left, rounded up.
  int? get daysRemaining => remaining == null
      ? null
      : (remaining!.inSeconds / Duration.secondsPerDay).ceil();
}

/// Applies the rules to an already signature-verified [license].
///
/// [lastSeen] is the latest time this installation has observed. Time never
/// runs backwards for expiry: the later of [now] and [lastSeen] is used.
LicenseEvaluation evaluateLicense({
  required License license,
  required DateTime now,
  required DateTime? lastSeen,
  required String deviceKeyHash,
  required LicensePlatform platform,
}) {
  if (license.applicationId != inventrixApplicationId) {
    return const LicenseEvaluation.unlicensed(LicenseProblem.wrongApplication);
  }
  if (license.platform != platform) {
    return const LicenseEvaluation.unlicensed(LicenseProblem.wrongPlatform);
  }
  if (license.devicePublicKeyHash != deviceKeyHash) {
    return const LicenseEvaluation.unlicensed(LicenseProblem.wrongDevice);
  }
  var effective = now.toUtc();
  if (lastSeen != null && lastSeen.isAfter(effective)) {
    effective = lastSeen;
  }
  final end = license.supportEnd;
  final support = end == null
      ? SupportStatus.none
      : effective.isBefore(end)
      ? SupportStatus.active
      : SupportStatus.expired;
  final expires = license.expiresAt;
  final remaining = expires == null
      ? null
      : expires.isAfter(effective)
      ? expires.difference(effective)
      : Duration.zero;

  LicenseEvaluation result(AccessMode mode, LicenseProblem problem) =>
      LicenseEvaluation(
        mode: mode,
        problem: problem,
        support: support,
        license: license,
        remaining: remaining,
      );

  // A lifetime licence has no date to cheat, so a wrong clock never locks it.
  if (expires == null) {
    return result(AccessMode.full, LicenseProblem.none);
  }
  final rolledBack =
      lastSeen != null &&
      now.toUtc().isBefore(lastSeen.subtract(clockTolerance));
  final beforeIssue = now.toUtc().isBefore(
    license.issuedAt.subtract(clockTolerance),
  );
  if (rolledBack || beforeIssue) {
    return result(AccessMode.readOnly, LicenseProblem.clockRolledBack);
  }
  if (!effective.isBefore(expires)) {
    return result(AccessMode.readOnly, LicenseProblem.expired);
  }
  if (effective.isBefore(license.startsAt.subtract(clockTolerance))) {
    return result(AccessMode.readOnly, LicenseProblem.notYetValid);
  }
  return result(AccessMode.full, LicenseProblem.none);
}
