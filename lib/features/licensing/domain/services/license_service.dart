import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:inventrix/core/constants/app_constants.dart';
import 'package:inventrix/core/services/clock.dart';
import 'package:inventrix/features/licensing/domain/repositories/licensing_ports.dart';
import 'package:license_core/license_core.dart';

/// Owns the licence state of this installation.
///
/// Lives outside the service locator, so restoring a backup never touches the
/// licence, and a backup never carries one to another device.
final class LicenseService {
  /// Creates the service. Call [load] before reading [current].
  LicenseService({
    required DeviceIdentityProvider devices,
    required LicenseStateStore store,
    required KeyRing keys,
    required LicensePlatform platform,
    Clock clock = const SystemClock(),
  }) : _devices = devices,
       _store = store,
       _keys = keys,
       _platform = platform,
       _clock = clock;

  final DeviceIdentityProvider _devices;
  final LicenseStateStore _store;
  final KeyRing _keys;
  final LicensePlatform _platform;
  final Clock _clock;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  DeviceIdentity? _identity;
  License? _license;
  String? _envelope;
  DateTime? _lastSeen;
  LicenseProblem _loadProblem = LicenseProblem.notActivated;

  /// Fires whenever [current] may have changed.
  Stream<void> get changes => _changes.stream;

  /// The device identity; `null` if the platform could not provide it.
  DeviceIdentity? get device => _identity;

  /// Fingerprint shown to the customer and bound into the licence.
  String? get fingerprint {
    final identity = _identity;
    return identity == null ? null : sha256Hex(identity.publicKey);
  }

  /// The state right now, computed on every call so a licence that runs out
  /// while the app is open stops allowing changes.
  LicenseEvaluation get current {
    final license = _license;
    final device = fingerprint;
    if (device == null) {
      return const LicenseEvaluation.unlicensed(
        LicenseProblem.deviceUnavailable,
      );
    }
    if (license == null) {
      return LicenseEvaluation.unlicensed(_loadProblem);
    }
    return evaluateLicense(
      license: license,
      now: _clock.now(),
      lastSeen: _lastSeen,
      deviceKeyHash: device,
      platform: _platform,
    );
  }

  /// Reads the identity and the stored licence. Never throws.
  Future<void> load() async {
    try {
      _identity = await _devices.identity();
    } on Object {
      _identity = null;
    }
    try {
      final text = await _store.read();
      if (text != null) {
        final state = decodeObject(text, 'licence state');
        _lastSeen = parseUtc(state['last_seen'], 'last_seen');
        final envelope = field<String>(state, 'license');
        _license = await _keys.openLicense(envelope);
        _envelope = envelope;
      }
    } on Object {
      // Kept on disk untouched until a new licence is imported.
      _license = null;
      _loadProblem = LicenseProblem.invalidLicense;
    }
    await refresh();
  }

  /// Records the latest time seen (clock rollback detection) and notifies.
  Future<void> refresh() async {
    final now = _clock.now();
    if (_lastSeen == null || now.isAfter(_lastSeen!)) {
      _lastSeen = now;
    }
    try {
      await _save();
    } on Object {
      // Retried on the next refresh; the in-memory value still applies.
    }
    _changes.add(null);
  }

  Future<void> _save() async {
    final envelope = _envelope;
    if (envelope == null) {
      return;
    }
    await _store.write(
      jsonEncode({'license': envelope, 'last_seen': formatUtc(_lastSeen)}),
    );
  }

  /// The activation request file, signed by the device key.
  Future<String> createRequest({
    required LicenseType plan,
    required String customerName,
    required String customerContact,
  }) async {
    final identity = _identity ??= await _devices.identity();
    final random = Random.secure();
    final request = ActivationRequest(
      requestId: List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join(),
      appVersion: AppConstants.appVersion,
      platform: _platform,
      devicePublicKey: identity.publicKey,
      hardwareBacked: identity.hardwareBacked,
      hardwareHint: identity.hardwareHint,
      requestedAt: _clock.now(),
      requestedPlan: plan,
      customerName: customerName.trim(),
      customerContact: customerContact.trim(),
      replacesLicenseId: _license?.licenseId,
    );
    return request.encode(
      await _devices.sign(Uint8List.fromList(request.signedBytes)),
    );
  }

  /// Verifies and stores a licence file. Throws [LicenseFormatException] with
  /// a customer-readable reason; the previous licence then stays in place.
  Future<License> activate(String envelope) async {
    final license = await _keys.openLicense(envelope.trim());
    final device = fingerprint;
    if (device == null) {
      throw const LicenseFormatException(
        'The secure key storage of this device is unavailable.',
      );
    }
    final old = _license;
    if (old != null &&
        old.devicePublicKeyHash == device &&
        license.issuedAt.isBefore(old.issuedAt)) {
      throw const LicenseFormatException(
        'This is an older licence than the one already installed.',
      );
    }
    final now = _clock.now();
    // A newly issued licence is trusted evidence of the time, so it may clear
    // a last-seen time left behind by a clock that was once set too far ahead.
    final newer = old == null || license.issuedAt.isAfter(old.issuedAt);
    final result = evaluateLicense(
      license: license,
      now: now,
      lastSeen: newer ? null : _lastSeen,
      deviceKeyHash: device,
      platform: _platform,
    );
    if (result.mode != AccessMode.full) {
      throw LicenseFormatException(switch (result.problem) {
        LicenseProblem.wrongDevice => 'This licence is for another device.',
        LicenseProblem.wrongPlatform => 'This licence is for another platform.',
        LicenseProblem.wrongApplication =>
          'This licence is for another application.',
        LicenseProblem.expired => 'This licence has already expired.',
        LicenseProblem.clockRolledBack || LicenseProblem.notYetValid =>
          'Check the date and time of this device, then try again.',
        _ => 'This licence cannot be activated.',
      });
    }
    if (newer) {
      _lastSeen = now;
    }
    _license = license;
    _envelope = envelope.trim();
    await _save();
    _changes.add(null);
    return license;
  }

  /// Verifies a signed release manifest for this platform.
  Future<ReleaseManifest> openRelease(String envelope) =>
      openReleaseManifest(_keys, envelope.trim(), _platform);

  /// Whether the support period covers [release].
  bool isEntitledTo(ReleaseManifest release) {
    final license = current.license;
    return license != null && release.isCoveredBy(license);
  }
}
