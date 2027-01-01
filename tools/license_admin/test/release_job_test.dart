import 'dart:io';

import 'package:license_admin/issuer.dart';
import 'package:license_admin/release_job.dart';
import 'package:license_admin/vault.dart';
import 'package:license_core/license_core.dart';
import 'package:test/test.dart';

const _pass = 'correct horse battery';
final _refused = throwsA(isA<AdminException>());

/// Made by the website's own code (tests/base-releases.test.mjs there).
String _fixture(String name) => File('test/fixtures/$name').readAsStringSync();

void main() {
  late Vault vault;
  late Issuer issuer;
  late File package;

  setUp(() async {
    final folder = Directory.systemTemp.createTempSync('release');
    vault = Vault(Directory('${folder.path}/vault'), iterations: 1000);
    await vault.createKey('k1', _pass);
    issuer = Issuer(vault);
    package = File('${folder.path}/Inventrix-v1.1.0.apk')
      ..writeAsStringSync('package');
  });

  test('a release job is signed once and repeats the same manifest', () async {
    final job = ReleaseJob.parse(_fixture('panel_release_job.json'));
    Future<String> sign(DateTime at) =>
        signReleaseJob(issuer, job, package, passphrase: _pass, now: () => at);
    final file = await sign(DateTime.utc(2027));
    final manifest = await openReleaseManifest(
      KeyRing.parse(vault.publicKeys),
      file,
      LicensePlatform.android,
    );
    expect(manifest.sizeBytes, 7);
    expect(manifest.sha256, sha256Hex('package'.codeUnits));
    expect(
      manifest.downloadUrl,
      'https://github.com/owner/releases/releases/download/v1.1.0/'
      'Inventrix-v1.1.0.apk',
    );
    // What the panel and this tool produce passes the app's checks.
    await openCheckedRelease(
      KeyRing.parse(vault.publicKeys),
      file,
      LicensePlatform.android,
      job.channel,
    );
    expect(await sign(DateTime.utc(2028)), file);
    package.writeAsStringSync('changed');
    await expectLater(sign(DateTime.utc(2028)), _refused);
  });

  test('a package with another name is refused', () async {
    final job = ReleaseJob.parse(_fixture('panel_release_job.json'));
    final other = File('${package.parent.path}/other.apk')
      ..writeAsStringSync('x');
    await expectLater(
      signReleaseJob(issuer, job, other, passphrase: _pass),
      _refused,
    );
  });

  test('a policy job becomes a verifiable policy', () async {
    final policy = parsePolicyJob(
      _fixture('panel_policy_job.json'),
      DateTime.utc(2027),
    );
    final file = await signPolicy(issuer, policy, _pass);
    final ring = KeyRing.parse(vault.publicKeys);
    final opened = await openUpdatePolicy(ring, file, LicensePlatform.android);
    expect(opened.minimumSupportedVersion, '1.0.1');
    await expectLater(
      openReleaseManifest(ring, file, LicensePlatform.android),
      throwsA(anything),
    );
  });

  test('versions are compared by number', () {
    expect(compareVersions('1.10.0', '1.9.0'), isPositive);
    expect(compareVersions('2.0.0-beta.1', '2.0.0'), isNegative);
    expect(
      () => compareVersions('1.0', '1.0.0'),
      throwsA(isA<LicenseFormatException>()),
    );
  });
}
