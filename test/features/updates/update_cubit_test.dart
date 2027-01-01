import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/updates/domain/update_installer.dart';
import 'package:inventrix/features/updates/domain/update_ports.dart';
import 'package:inventrix/features/updates/domain/update_service.dart';
import 'package:inventrix/features/updates/presentation/bloc/update_cubit.dart';
import 'package:license_core/license_core.dart';

final _seed = List<int>.filled(32, 7);

final class _Source implements ReleaseRecordSource {
  List<String> releases = [];
  @override
  Future<List<String>> releaseManifests(String p, String c) async => releases;
  @override
  Future<String?> updatePolicy(String p, String c) async => null;
}

final class _Store implements UpdateCache {
  String? text;
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String value) async => text = value;
}

final class _Downloader implements PackageDownloader {
  DownloadProblem? problem;
  int calls = 0;
  @override
  Future<String> download(
    ReleaseManifest release, {
    required DownloadCancel cancel,
    required void Function(int) onProgress,
    required void Function() onVerifying,
  }) async {
    calls++;
    if (problem != null) {
      throw DownloadException(problem!);
    }
    onProgress(release.sizeBytes);
    onVerifying();
    return '/package';
  }
}

final class _Installer implements UpdateInstaller {
  InstallStart start = InstallStart.handedOver;
  int installs = 0;
  final controller = StreamController<String>.broadcast();
  @override
  Stream<String> get failures => controller.stream;
  @override
  Future<InstallStart> install(ReleaseManifest r, String path) async {
    installs++;
    return start;
  }

  @override
  Future<void> openPermissionSettings() async {}
  @override
  Future<String?> takeLastFailure() async => 'Disk full.';
}

void main() {
  late _Source source;
  late _Store pending;
  late _Downloader downloader;
  late _Installer installer;
  late UpdateService service;

  Future<String> release(String version) => signEnvelope(
    context: releaseContext,
    keyId: 'k',
    privateKeySeed: _seed,
    payload: ReleaseManifest(
      releaseId: 'r$version',
      version: version,
      platform: LicensePlatform.android,
      buildNumber: 9,
      fileName: 'a.apk',
      sizeBytes: 10,
      sha256: 'a' * 64,
      minimumSupportedVersion: '1.0.0',
      releasedAt: DateTime.utc(2027, 1, 5),
      notes: '',
      channel: 'stable',
      downloadUrl: 'https://github.com/o/r/releases/download/t/a.apk',
    ).toJson(),
  );

  Future<UpdateCubit> cubit({String installed = '1.0.0'}) async {
    final c = UpdateCubit(
      service: service,
      downloader: downloader,
      installer: installer,
      pending: pending,
      installedVersion: installed,
      installedBuild: 9,
    );
    addTearDown(c.close);
    return c;
  }

  Future<void> reset() async {
    source = _Source();
    pending = _Store();
    downloader = _Downloader();
    installer = _Installer();
    service = UpdateService(
      source: source,
      cache: _Store(),
      keys: KeyRing({'k': await publicKeyOf(_seed)}),
      platform: LicensePlatform.android,
      license: () => License(
        licenseId: 'L',
        customerId: 'C',
        customerName: 'Shop',
        type: LicenseType.lifetime,
        platform: LicensePlatform.android,
        devicePublicKeyHash: 'h',
        issuedAt: DateTime.utc(2027),
        startsAt: DateTime.utc(2027),
        expiresAt: null,
        supportStart: DateTime.utc(2027),
        supportEnd: DateTime.utc(2028),
        signingKeyId: 'k',
      ),
      installedVersion: '1.0.0',
      installedBuild: 9,
    );
    source.releases = [await release('1.1.0')];
    await service.refresh();
  }

  test('nothing is downloaded or installed unless asked', () async {
    await reset();
    final c = await cubit();
    await c.checkNow();
    expect(c.state.status.available!.version, '1.1.0');
    expect(downloader.calls, 0);
    await c.install();
    expect(installer.installs, 0);
    expect(c.state.stage, UpdateStage.failed);
  });

  test('download, confirm, install; the file is checked again', () async {
    await reset();
    final c = await cubit();
    await c.download();
    expect(c.state.stage, UpdateStage.ready);
    await c.install();
    expect(downloader.calls, 2);
    expect(installer.installs, 1);
    expect(c.state.stage, UpdateStage.installing);
    expect(pending.text, contains('1.1.0'));
    installer.controller.add('Installation was cancelled.');
    await Future<void>.delayed(Duration.zero);
    expect(c.state.stage, UpdateStage.failed);
    expect(pending.text, '');
  });

  test('a withdrawn release is not installed', () async {
    await reset();
    final c = await cubit();
    await c.download();
    source.releases = [await release('1.2.0')];
    await service.refresh();
    await c.install();
    expect(installer.installs, 0);
    expect(c.state.stage, UpdateStage.failed);
  });

  test('a missing permission is reported, a bad download too', () async {
    await reset();
    installer.start = InstallStart.needsPermission;
    final c = await cubit();
    await c.download();
    await c.install();
    expect(c.state.stage, UpdateStage.needsPermission);
    expect(pending.text, '');
    downloader.problem = DownloadProblem.mismatch;
    await c.download();
    expect(c.state.stage, UpdateStage.failed);
    expect(c.state.message, contains('deleted'));
    downloader.problem = DownloadProblem.cancelled;
    await c.download();
    expect(c.state.stage, UpdateStage.idle);
  });

  test('the next start says how the installation ended', () async {
    await reset();
    pending.text = '{"version":"1.1.0","build":9}';
    final done = await cubit(installed: '1.1.0');
    await done.reportPreviousInstall();
    expect(done.state.notice, contains('updated'));
    expect(pending.text, '');

    pending.text = '{"version":"1.1.0","build":9}';
    final failed = await cubit();
    await failed.reportPreviousInstall();
    expect(failed.state.notice, contains('Disk full.'));
  });
}
