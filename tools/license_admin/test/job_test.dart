import 'dart:convert';
import 'dart:io';

import 'package:license_admin/issuer.dart';
import 'package:license_admin/job.dart';
import 'package:license_admin/reconcile.dart';
import 'package:license_admin/vault.dart';
import 'package:license_core/license_core.dart';
import 'package:test/test.dart';

const _pass = 'correct horse battery';
final _refused = throwsA(isA<AdminException>());

/// Made by the website's own code and test keys (see tests/base-files.test.mjs
/// in the website repository), so this also checks that both sides agree.
String _panelJob() => File('test/fixtures/panel_job.json').readAsStringSync();

String _changed(Map<String, Object?> changes) => jsonEncode({
  ...jsonDecode(_panelJob()) as Map<String, Object?>,
  ...changes,
});

void main() {
  late Vault vault;
  late Issuer issuer;

  setUp(() async {
    vault = Vault(
      Directory.systemTemp.createTempSync('vault'),
      iterations: 1000,
    );
    await vault.createKey('k1', _pass);
    issuer = Issuer(vault, now: () => DateTime.utc(2027, 1, 10));
  });

  Future<License> run(IssuanceJob job) async {
    final file = await runJob(issuer, job, passphrase: _pass);
    return KeyRing.parse(vault.publicKeys).openLicense(file);
  }

  test('a job from the panel is signed once', () async {
    final job = IssuanceJob.parse(_panelJob());
    final license = await run(job);
    expect(license.customerId, 'cust1');
    expect(license.type, LicenseType.yearly);
    expect(license.supportEnd, DateTime.utc(2028, 1, 10));
    await expectLater(run(job), _refused);
    expect(vault.readLedger(), hasLength(1));
  });

  test('a job that disagrees with its request is refused', () {
    for (final changes in <Map<String, Object?>>[
      {'platform': 'windows'},
      {'request_id': 'REQ-2'},
    ]) {
      final job = IssuanceJob.parse(_changed(changes));
      expect(() => describeJob(issuer, job), _refused);
    }
    expect(
      () => IssuanceJob.parse(_changed({'application_id': 'x'})),
      _refused,
    );
    expect(() => IssuanceJob.parse(_changed({'action': 'delete'})), _refused);
  });

  test('a support job must name the right customer', () async {
    final first = await run(IssuanceJob.parse(_panelJob()));
    String support(String customer) => _changed({
      'action': 'support',
      'job_id': 'JOB-support',
      'customer_id': customer,
      'license_id': first.licenseId,
      'support_months': 12,
    });
    await expectLater(run(IssuanceJob.parse(support('other'))), _refused);
    final renewed = await run(IssuanceJob.parse(support('cust1')));
    expect(renewed.expiresAt, first.expiresAt);
    expect(renewed.supportEnd, DateTime.utc(2029, 1, 10));
  });

  test(
    'reconcile reports what the panel is missing or has differently',
    () async {
      final license = await run(IssuanceJob.parse(_panelJob()));
      final record = vault.readLedger().single;
      String backup(List<Map<String, Object?>> licenses) => jsonEncode({
        'format': 'inventrix-panel-backup',
        'version': 1,
        'licenses': licenses,
      });
      final same = {
        'id': license.licenseId,
        'customerId': 'cust1',
        'status': 'active',
        'signedLicense': record['file'],
      };
      expect(reconcile(vault.readLedger(), backup([same])), isEmpty);
      expect(
        reconcile(vault.readLedger(), backup([])).single,
        contains('not in the panel'),
      );
      expect(
        reconcile(
          vault.readLedger(),
          backup([
            {...same, 'status': 'superseded'},
          ]),
        ).single,
        contains('panel says superseded'),
      );
    },
  );
}
