import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/updates/domain/update_ports.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:license_core/license_core.dart';

final _seed = List<int>.filled(32, 7);

Future<String> _release(
  String version, {
  int build = 10,
  String channel = 'stable',
  String minimum = '1.0.0',
  DateTime? at,
  LicensePlatform platform = LicensePlatform.android,
  String? url,
  List<int>? seed,
}) => signEnvelope(
  context: releaseContext,
  keyId: 'k',
  privateKeySeed: seed ?? _seed,
  payload: ReleaseManifest(
    releaseId: 'r-$version-$build-$channel',
    version: version,
    platform: platform,
    buildNumber: build,
    fileName: 'Inventrix-v$version.apk',
    sizeBytes: 5,
    sha256: 'a' * 64,
    minimumSupportedVersion: minimum,
    releasedAt: at ?? DateTime.utc(2027, 1, 5),
    notes: 'n',
    channel: channel,
    downloadUrl:
        url ??
        'https://github.com/o/r/releases/download/v$version/'
            'Inventrix-v$version.apk',
  ).toJson(),
);

Future<String> _policy(
  String minimum, {
  bool mandatory = true,
  DateTime? issued,
  String latest = '1.2.0',
}) => signEnvelope(
  context: policyContext,
  keyId: 'k',
  privateKeySeed: _seed,
  payload: UpdatePolicy(
    platform: LicensePlatform.android,
    channel: 'stable',
    latestVersion: latest,
    recommendedVersion: latest,
    minimumSupportedVersion: minimum,
    mandatory: mandatory,
    releaseId: 'r',
    issuedAt: issued ?? DateTime.utc(2027, 1, 8),
  ).toJson(),
);

License _license(DateTime? supportEnd) => License(
  licenseId: 'L',
  customerId: 'C',
  customerName: 'Shop',
  type: LicenseType.lifetime,
  platform: LicensePlatform.android,
  devicePublicKeyHash: 'h',
  issuedAt: DateTime.utc(2027),
  startsAt: DateTime.utc(2027),
  expiresAt: null,
  supportStart: supportEnd == null ? null : DateTime.utc(2027),
  supportEnd: supportEnd,
  signingKeyId: 'k',
);

final class _Source implements ReleaseRecordSource {
  Map<String, List<String>> releases = {};
  Map<String, String> policies = {};
  Object? error;
  int calls = 0;
  Completer<void>? hold;

  @override
  Future<List<String>> releaseManifests(String platform, String channel) async {
    calls++;
    await hold?.future;
    if (error != null) {
      throw error!;
    }
    return releases[channel] ?? [];
  }

  @override
  Future<String?> updatePolicy(String platform, String channel) async =>
      policies[channel];
}

final class _Cache implements UpdateCache {
  String? text;
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String value) async => text = value;
}

void main() {
  late _Source source;
  late _Cache cache;
  License? license;

  Future<UpdateService> service({
    String installed = '1.0.0',
    int build = 2,
    String channel = 'stable',
  }) async => UpdateService(
    source: source,
    cache: cache,
    keys: KeyRing({'k': await publicKeyOf(_seed)}),
    platform: LicensePlatform.android,
    license: () => license,
    installedVersion: installed,
    installedBuild: build,
    channel: channel,
    timeout: const Duration(milliseconds: 200),
  );

  void reset() {
    source = _Source();
    cache = _Cache();
    license = _license(DateTime.utc(2028));
  }

  test('offers the newest release by number, not by text', () async {
    reset();
    source.releases['stable'] = [
      await _release('1.9.0'),
      await _release('1.10.0'),
      await _release('0.9.0'),
    ];
    final updates = await service();
    await updates.refresh();
    expect(updates.check, UpdateCheck.current);
    expect(updates.status.available!.version, '1.10.0');
    expect(updates.status.required, isFalse);
  });

  test('the build number separates releases of one version', () async {
    reset();
    source.releases['stable'] = [await _release('1.0.0', build: 3)];
    final updates = await service();
    await updates.refresh();
    expect(updates.status.available!.buildNumber, 3);
    final same = await service(build: 3);
    await same.load();
    expect(same.status.available, isNull);
  });

  test('only releases published within support are offered', () async {
    reset();
    license = _license(DateTime.utc(2027, 2));
    source.releases['stable'] = [
      await _release('1.1.0'),
      await _release('1.2.0', at: DateTime.utc(2027, 3), minimum: '1.2.0'),
    ];
    final updates = await service();
    await updates.refresh();
    expect(updates.status.latest!.version, '1.2.0');
    expect(updates.status.available!.version, '1.1.0');
    expect(updates.status.newerNeedsSupport, isTrue);
    expect(updates.status.belowMinimum, isTrue);
    // 1.1.0 does not reach the minimum, so nothing may be forced.
    expect(updates.status.required, isFalse);
    license = _license(null);
    expect(updates.status.available, isNull);
    license = null;
    expect(updates.status.available, isNull);
    expect(updates.status.required, isFalse);
  });

  test('a mandatory policy requires the update when covered', () async {
    reset();
    source.releases['stable'] = [await _release('1.2.0')];
    source.policies['stable'] = await _policy('1.1.0');
    final updates = await service();
    await updates.refresh();
    expect(updates.status.required, isTrue);
    expect(updates.status.minimumSupportedVersion, '1.1.0');

    source.policies['stable'] = await _policy(
      '1.1.0',
      mandatory: false,
      issued: DateTime.utc(2027, 1, 9),
    );
    await updates.refresh();
    expect(updates.status.belowMinimum, isTrue);
    expect(updates.status.required, isFalse);
  });

  test('a release newer than the policy sets the minimum', () async {
    reset();
    source.releases['stable'] = [
      await _release('1.3.0', minimum: '1.2.0', at: DateTime.utc(2027, 2)),
    ];
    source.policies['stable'] = await _policy('1.0.0', mandatory: false);
    final updates = await service();
    await updates.refresh();
    expect(updates.status.required, isTrue);
  });

  test('unsigned, forged, foreign and odd records are dropped', () async {
    reset();
    source.releases['stable'] = [
      '',
      '{"version":"9.0.0"}',
      await _release('9.0.0', seed: List.filled(32, 1)),
      await _release('9.0.1', platform: LicensePlatform.windows),
      await _release('9.0.2', channel: 'beta'),
      await _release('9.0.3', url: 'https://example.com/Inventrix-v9.0.3.apk'),
      await _release('1.1.0'),
    ];
    // A policy signed as a release is not a policy.
    source.policies['stable'] = await _release('1.1.0');
    final updates = await service();
    await updates.refresh();
    expect(updates.status.latest!.version, '1.1.0');
    expect(updates.rejectedRecords, 7);
    expect(updates.status.minimumSupportedVersion, '1.0.0');
  });

  test('offline keeps what was verified earlier', () async {
    reset();
    source.releases['stable'] = [await _release('1.1.0')];
    await (await service()).refresh();

    source.error = const UpdateSourceException('no network');
    final updates = await service();
    await updates.refresh();
    expect(updates.check, UpdateCheck.failed);
    expect(updates.status.available!.version, '1.1.0');
    expect(updates.status.required, isFalse);

    // An edited cache is verified like anything else.
    cache.text = cache.text!.replaceAll('signature', 'other');
    final damaged = await service();
    await damaged.load();
    expect(damaged.status.latest, isNull);
  });

  test('an older policy cannot return, even after withdrawal', () async {
    reset();
    source.releases['stable'] = [await _release('1.2.0')];
    final old = await _policy('1.1.0', issued: DateTime.utc(2027, 1, 6));
    source.policies['stable'] = await _policy('1.0.0');
    await (await service()).refresh();
    source.policies['stable'] = old;
    final updates = await service();
    await updates.refresh();
    expect(updates.status.minimumSupportedVersion, '1.0.0');

    source.policies.clear();
    await updates.refresh();
    source.policies['stable'] = old;
    await updates.refresh();
    expect(updates.status.required, isFalse);
  });

  test('a withdrawn release disappears', () async {
    reset();
    source.releases['stable'] = [await _release('1.1.0')];
    final updates = await service();
    await updates.refresh();
    source.releases.clear();
    await updates.refresh();
    expect(updates.status.latest, isNull);
  });

  test('beta builds follow both channels, stable builds one', () async {
    reset();
    source.releases = {
      'stable': [await _release('1.1.0')],
      'beta': [await _release('1.2.0', channel: 'beta')],
    };
    final stable = await service();
    await stable.refresh();
    expect(stable.status.latest!.version, '1.1.0');
    final beta = await service(channel: 'beta');
    await beta.refresh();
    expect(beta.status.latest!.version, '1.2.0');
  });

  test('concurrent checks share one request, and a hang times out', () async {
    reset();
    source.hold = Completer<void>();
    final updates = await service();
    await Future.wait([updates.refresh(), updates.refresh()]);
    expect(source.calls, 1);
    expect(updates.check, UpdateCheck.failed);
  });

  test('an unconfigured build says so', () async {
    reset();
    source.error = const UpdateSourceException('none', configured: false);
    final updates = await service();
    await updates.refresh();
    expect(updates.check, UpdateCheck.notConfigured);
  });

  test('each offered release is announced once', () async {
    reset();
    source.releases['stable'] = [await _release('1.1.0')];
    final updates = await service();
    await updates.refresh();
    expect(await updates.claimAnnouncement(), isTrue);
    expect(await updates.claimAnnouncement(), isFalse);
    expect(await (await service()).claimAnnouncement(), isFalse);
  });
}
