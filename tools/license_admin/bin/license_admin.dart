import 'dart:io';

import 'package:args/args.dart';
import 'package:license_admin/issuer.dart';
import 'package:license_admin/job.dart';
import 'package:license_admin/reconcile.dart';
import 'package:license_admin/release_job.dart';
import 'package:license_admin/vault.dart';
import 'package:license_core/license_core.dart';

const _usage = '''
RKInventrix licence administrator

  init      --key-id 2027a                     create or rotate the signing key
  pubkeys                                      public keys to embed in the app
  inspect   --request FILE
  job       --file FILE --out FILE [--additional-seat] [--approve-trial-reset]
            signs a job exported by the admin panel
  release-job --file FILE --package FILE --out FILE
            signs a release exported by the admin panel
  policy-job  --file FILE --out FILE
            signs an update policy exported by the admin panel
  reconcile --panel FILE   compares the ledger with a panel backup
  export-all --out FOLDER  every signed licence, oldest first
  issue     --request FILE --plan trial|monthly|yearly|lifetime --customer ID
            --out FILE [--support] [--replaces LIC] [--additional-seat]
            [--approve-trial-reset]
  support   --license LIC --months 12 --out FILE
  export    --license LIC --out FILE
  history
  audit
  release   --package FILE --platform android|windows --version 1.1.0
            --build 3 --min-version 1.0.0 --notes TEXT --out FILE

All commands accept --vault DIR (default: ./vault).''';

String _passphrase() {
  stderr.write('Passphrase: ');
  if (stdin.hasTerminal) {
    stdin.echoMode = false;
  }
  final value = stdin.readLineSync() ?? '';
  if (stdin.hasTerminal) {
    stdin.echoMode = true;
    stderr.writeln();
  }
  return value;
}

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('vault', defaultsTo: 'vault')
    ..addOption('key-id')
    ..addOption('request')
    ..addOption('file')
    ..addOption('panel')
    ..addOption('plan', allowed: LicenseType.values.map((t) => t.name))
    ..addOption('customer')
    ..addOption('out')
    ..addOption('replaces')
    ..addOption('license')
    ..addOption('months')
    ..addOption('package')
    ..addOption('platform', allowed: LicensePlatform.values.map((t) => t.name))
    ..addOption('version')
    ..addOption('build')
    ..addOption('min-version')
    ..addOption('notes', defaultsTo: '')
    ..addFlag('support', negatable: false)
    ..addFlag('additional-seat', negatable: false)
    ..addFlag('approve-trial-reset', negatable: false);
  try {
    final args = parser.parse(arguments);
    String need(String name) =>
        args.option(name) ?? (throw AdminException('--$name is required.'));
    final vault = Vault(Directory(need('vault')));
    final issuer = Issuer(vault);
    void save(String text) {
      File(need('out')).writeAsStringSync(text, flush: true);
      stdout.writeln('Written ${need('out')}');
    }

    switch (args.rest.firstOrNull) {
      case 'init':
        await vault.createKey(need('key-id'), _passphrase());
        stdout.writeln(vault.publicKeys);
      case 'pubkeys':
        stdout.writeln(vault.publicKeys);
      case 'inspect':
        final r = issuer.readRequest(File(need('request')).readAsStringSync());
        stdout.writeln(
          'Customer: ${r.customerName} ${r.customerContact}\n'
          'Plan asked: ${r.requestedPlan.name}\n'
          'Platform: ${r.platform.name}, app ${r.appVersion}\n'
          'Device: ${r.fingerprint}\n'
          'Hardware-backed key: ${r.hardwareBacked}\n'
          'Replaces: ${r.replacesLicenseId ?? '-'}',
        );
      case 'job':
        need('out');
        final job = IssuanceJob.parse(File(need('file')).readAsStringSync());
        stdout.writeln(describeJob(issuer, job));
        stdout.write('Type "yes" to sign: ');
        if (stdin.readLineSync() != 'yes') {
          throw const AdminException('Nothing was signed.');
        }
        save(
          await runJob(
            issuer,
            job,
            additionalSeat: args.flag('additional-seat'),
            approveTrialReset: args.flag('approve-trial-reset'),
            passphrase: _passphrase(),
          ),
        );
      case 'release-job':
        need('out');
        final release = ReleaseJob.parse(File(need('file')).readAsStringSync());
        final package = File(need('package'));
        stdout.writeln(release.summary);
        stdout.write('Type "yes" to sign: ');
        if (stdin.readLineSync() != 'yes') {
          throw const AdminException('Nothing was signed.');
        }
        save(
          await signReleaseJob(
            issuer,
            release,
            package,
            passphrase: _passphrase(),
          ),
        );
      case 'policy-job':
        need('out');
        final policy = parsePolicyJob(
          File(need('file')).readAsStringSync(),
          DateTime.now().toUtc(),
        );
        stdout.writeln(
          '${policy.platform.name} ${policy.channel}: '
          'latest ${policy.latestVersion}, '
          'recommended ${policy.recommendedVersion}, '
          'minimum ${policy.minimumSupportedVersion}, '
          'mandatory ${policy.mandatory}',
        );
        stdout.write('Type "yes" to sign: ');
        if (stdin.readLineSync() != 'yes') {
          throw const AdminException('Nothing was signed.');
        }
        save(await signPolicy(issuer, policy, _passphrase()));
      case 'reconcile':
        final differences = reconcile(
          vault.readLedger(),
          File(need('panel')).readAsStringSync(),
        );
        stdout.writeln(
          differences.isEmpty
              ? 'The panel matches the ledger.'
              : differences.join('\n'),
        );
        exitCode = differences.isEmpty ? 0 : 2;
      case 'export-all':
        final folder = Directory(need('out'))..createSync(recursive: true);
        final ledger = vault.readLedger();
        for (var i = 0; i < ledger.length; i++) {
          final number = '${i + 1}'.padLeft(4, '0');
          File(
            '${folder.path}/$number-${ledger[i]['license_id']}.json',
          ).writeAsStringSync(ledger[i]['file']! as String, flush: true);
        }
        stdout.writeln('Written ${ledger.length} files to ${folder.path}');
      case 'issue':
        need('out');
        save(
          await issuer.issue(
            requestText: File(need('request')).readAsStringSync(),
            type: LicenseType.values.byName(need('plan')),
            customerId: need('customer'),
            withSupport: args.flag('support'),
            replaces: args.option('replaces'),
            additionalSeat: args.flag('additional-seat'),
            approveTrialReset: args.flag('approve-trial-reset'),
            passphrase: _passphrase(),
          ),
        );
      case 'support':
        need('out');
        save(
          await issuer.renewSupport(
            licenseId: need('license'),
            months: int.parse(need('months')),
            passphrase: _passphrase(),
          ),
        );
      case 'export':
        save(issuer.export(need('license')));
      case 'history':
        for (final r in vault.readLedger()) {
          stdout.writeln(
            '${r['license_id']}  ${r['customer_id']}  ${r['type']}  '
            '${r['state']}  expires ${r['expires_at'] ?? 'never'}  '
            'support ${r['support_end'] ?? '-'}',
          );
        }
      case 'audit':
        stdout.writeln(
          vault.auditIsIntact() ? 'Audit log intact.' : 'TAMPERED',
        );
      case 'release':
        need('out');
        final bytes = File(need('package')).readAsBytesSync();
        save(
          await issuer.signRelease(
            ReleaseManifest(
              releaseId: randomId('REL'),
              version: need('version'),
              platform: LicensePlatform.values.byName(need('platform')),
              buildNumber: int.parse(need('build')),
              fileName: File(need('package')).uri.pathSegments.last,
              sizeBytes: bytes.length,
              sha256: sha256Hex(bytes),
              minimumSupportedVersion: need('min-version'),
              releasedAt: DateTime.now().toUtc(),
              notes: args.option('notes')!,
              channel: 'stable',
            ),
            _passphrase(),
          ),
        );
      default:
        stdout.writeln(_usage);
    }
  } on Exception catch (error) {
    stderr.writeln('Error: $error');
    exitCode = 1;
  }
}
