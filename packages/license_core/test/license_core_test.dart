import 'dart:convert';

import 'package:license_core/license_core.dart';
import 'package:test/test.dart';

final _seed = List<int>.generate(32, (i) => i);
final _issued = DateTime.utc(2027, 1, 1, 10);

License _license(
  LicenseType type, {
  DateTime? supportEnd,
  String device = 'device-a',
  String applicationId = inventrixApplicationId,
  String keyId = 'k1',
}) => License(
  licenseId: 'L1',
  customerId: 'C1',
  customerName: 'Shop',
  applicationId: applicationId,
  type: type,
  platform: LicensePlatform.android,
  devicePublicKeyHash: device,
  issuedAt: _issued,
  startsAt: _issued,
  expiresAt: expiryFor(type, _issued),
  supportStart: supportEnd == null ? null : _issued,
  supportEnd: supportEnd,
  signingKeyId: keyId,
);

LicenseEvaluation _at(
  License license,
  DateTime now, {
  DateTime? lastSeen,
  String device = 'device-a',
  LicensePlatform platform = LicensePlatform.android,
}) => evaluateLicense(
  license: license,
  now: now,
  lastSeen: lastSeen,
  deviceKeyHash: device,
  platform: platform,
);

Future<KeyRing> _ring() async => KeyRing({'k1': await publicKeyOf(_seed)});

Future<String> _sign(License license, {String context = licenseContext}) =>
    signEnvelope(
      payload: license.toJson(),
      context: context,
      keyId: 'k1',
      privateKeySeed: _seed,
    );

final _rejected = throwsA(isA<LicenseFormatException>());

void main() {
  group('signature', () {
    test('a signed licence opens', () async {
      final ring = await _ring();
      for (final type in LicenseType.values) {
        final opened = await ring.openLicense(await _sign(_license(type)));
        expect(opened.type, type);
      }
    });

    test('a changed payload is rejected', () async {
      final ring = await _ring();
      final outer = jsonDecode(
        await _sign(_license(LicenseType.trial)),
      ) as Map<String, Object?>;
      final payload = utf8
          .decode(base64.decode(outer['payload']! as String))
          .replaceFirst('2027-01-15', '2099-01-15');
      outer['payload'] = base64.encode(utf8.encode(payload));
      await expectLater(ring.openLicense(jsonEncode(outer)), _rejected);
    });

    test('unknown key, wrong key and wrong document type', () async {
      final license = await _sign(_license(LicenseType.yearly));
      await expectLater(const KeyRing({}).openLicense(license), _rejected);
      final other = KeyRing({'k1': await publicKeyOf(List.filled(32, 9))});
      await expectLater(other.openLicense(license), _rejected);
      final asRelease = await _sign(
        _license(LicenseType.yearly),
        context: releaseContext,
      );
      await expectLater((await _ring()).openLicense(asRelease), _rejected);
      await expectLater((await _ring()).openLicense('plain text'), _rejected);
    });

    test('rotation keeps old licences valid', () async {
      final ring = KeyRing({
        'k1': await publicKeyOf(_seed),
        'k2': await publicKeyOf(List.filled(32, 7)),
      });
      final newer = await signEnvelope(
        payload: _license(LicenseType.yearly, keyId: 'k2').toJson(),
        context: licenseContext,
        keyId: 'k2',
        privateKeySeed: List.filled(32, 7),
      );
      expect((await ring.openLicense(newer)).signingKeyId, 'k2');
      await ring.openLicense(await _sign(_license(LicenseType.monthly)));
    });
  });

  group('evaluation', () {
    test('trial lasts exactly 14 days', () {
      final trial = _license(LicenseType.trial);
      final end = _issued.add(const Duration(days: 14));
      expect(_at(trial, _issued).daysRemaining, 14);
      expect(
        _at(trial, end.subtract(const Duration(seconds: 1))).mode,
        AccessMode.full,
      );
      expect(_at(trial, end).problem, LicenseProblem.expired);
      expect(_at(trial, end).mode, AccessMode.readOnly);
    });

    test('monthly and yearly expire', () {
      expect(
        _at(_license(LicenseType.monthly), DateTime.utc(2027, 2, 2)).mode,
        AccessMode.readOnly,
      );
      expect(
        _at(_license(LicenseType.yearly), DateTime.utc(2027, 12)).mode,
        AccessMode.full,
      );
      expect(
        _at(_license(LicenseType.yearly), DateTime.utc(2028, 1, 2)).mode,
        AccessMode.readOnly,
      );
    });

    test('lifetime works without support, forever, on any clock', () {
      final license = _license(
        LicenseType.lifetime,
        supportEnd: DateTime.utc(2028),
      );
      final later = _at(license, DateTime.utc(2090));
      expect(later.mode, AccessMode.full);
      expect(later.support, SupportStatus.expired);
      expect(
        _at(license, DateTime.utc(2000), lastSeen: DateTime.utc(2090)).mode,
        AccessMode.full,
      );
    });

    test('expired support never blocks a running licence', () {
      final result = _at(
        _license(LicenseType.yearly, supportEnd: DateTime.utc(2027, 2)),
        DateTime.utc(2027, 6),
      );
      expect(result.mode, AccessMode.full);
      expect(result.support, SupportStatus.expired);
    });

    test('turning the clock back does not add time', () {
      final result = _at(
        _license(LicenseType.monthly),
        DateTime.utc(2027, 1, 5),
        lastSeen: DateTime.utc(2027, 3),
      );
      expect(result.mode, AccessMode.readOnly);
      expect(result.problem, LicenseProblem.clockRolledBack);
    });

    test('a clock set before the issue date is rejected', () {
      expect(
        _at(_license(LicenseType.trial), DateTime.utc(2020)).problem,
        LicenseProblem.clockRolledBack,
      );
    });

    test('wrong device, platform or application', () {
      final license = _license(LicenseType.yearly);
      expect(
        _at(license, _issued, device: 'device-b').problem,
        LicenseProblem.wrongDevice,
      );
      expect(
        _at(license, _issued, platform: LicensePlatform.windows).problem,
        LicenseProblem.wrongPlatform,
      );
      expect(
        _at(
          _license(LicenseType.yearly, applicationId: 'x.y'),
          _issued,
        ).problem,
        LicenseProblem.wrongApplication,
      );
    });

    test('month arithmetic clamps to month end', () {
      expect(
        addMonths(DateTime.utc(2027, 1, 31), 1),
        DateTime.utc(2027, 2, 28),
      );
      expect(
        addMonths(DateTime.utc(2028, 2, 29), 12),
        DateTime.utc(2029, 2, 28),
      );
    });

    test('only lifetime may omit expiry', () {
      final json = _license(LicenseType.yearly).toJson()..['expires_at'] = null;
      expect(() => License.fromJson(json), _rejected);
    });
  });

  group('pricing', () {
    test('published amounts', () {
      expect(monthlyLicensePaise, 41658);
      expect(monthlySupportPaise, 16658);
      expect(planPrices[2].subtotalPaise(withSupport: true), 699800);
      expect(planPrices[3].subtotalPaise(withSupport: true), 2199800);
      expect(
        planPrices[2].gstPaise(withSupport: false, rateBasisPoints: 1800),
        89982,
      );
      expect(formatRupees(2199800), '₹21,998');
      expect(formatRupees(41658), '₹416.58');
    });
  });

  group('updates', () {
    final release = ReleaseManifest(
      releaseId: 'R1',
      version: '1.1.0',
      platform: LicensePlatform.android,
      buildNumber: 3,
      fileName: 'inventrix.apk',
      sizeBytes: 1,
      sha256: sha256Hex([1]),
      minimumSupportedVersion: '1.0.0',
      releasedAt: DateTime.utc(2027, 6),
      notes: '',
      channel: 'stable',
    );

    test('entitlement follows the support period', () {
      expect(release.isCoveredBy(_license(LicenseType.lifetime)), isFalse);
      expect(
        release.isCoveredBy(
          _license(LicenseType.lifetime, supportEnd: DateTime.utc(2028)),
        ),
        isTrue,
      );
      expect(
        release.isCoveredBy(
          _license(LicenseType.lifetime, supportEnd: DateTime.utc(2027, 2)),
        ),
        isFalse,
      );
    });

    test('manifest must be signed and for this platform', () async {
      final signed = await signEnvelope(
        payload: release.toJson(),
        context: releaseContext,
        keyId: 'k1',
        privateKeySeed: _seed,
      );
      final ring = await _ring();
      await openReleaseManifest(ring, signed, LicensePlatform.android);
      await expectLater(
        openReleaseManifest(ring, signed, LicensePlatform.windows),
        _rejected,
      );
    });
  });

  test('an activation request round-trips without private data', () {
    final request = ActivationRequest(
      requestId: 'Q1',
      appVersion: '1.0.1',
      platform: LicensePlatform.windows,
      devicePublicKey: const [1, 2, 3],
      hardwareBacked: true,
      hardwareHint: 'hint',
      requestedAt: _issued,
      requestedPlan: LicenseType.trial,
      customerName: 'Shop',
      customerContact: '',
      replacesLicenseId: null,
    );
    final decoded = ActivationRequest.decode(request.encode(const [4]));
    expect(decoded.request.signedBytes, request.signedBytes);
    expect(decoded.signature, const [4]);
  });

  test('versions compare by number, and bad ones are refused', () {
    expect(compareVersions('1.10.0', '1.9.9'), isPositive);
    expect(compareVersions('2.0.0-beta.1', '2.0.0'), isNegative);
    expect(compareVersions('1.0.0', '1.0.0'), 0);
    for (final bad in ['1.0', 'v1.0.0', '1.0.0+2', '']) {
      expect(
        () => compareVersions(bad, '1.0.0'),
        throwsA(isA<LicenseFormatException>()),
      );
    }
  });
}
