import 'package:license_core/license_core.dart';

import 'issuer.dart';
import 'vault.dart';

const String jobFormat = 'inventrix-issuance-job';

/// A job exported by the admin panel. It is an unsigned proposal: the ledger
/// rules and the device signature still decide what may be signed, and the
/// overrides (trial reset, extra seat) can only be given on the command line.
final class IssuanceJob {
  const IssuanceJob._({
    required this.jobId,
    required this.customerId,
    required this.customerName,
    this.requestText,
    this.requestId,
    this.type,
    this.platform,
    this.withSupport = false,
    this.replaces,
    this.licenseId,
    this.supportMonths,
  });

  factory IssuanceJob.parse(String text) {
    final json = decodeObject(text, 'issuance job');
    if (json['format'] != jobFormat || json['version'] != 1) {
      throw const AdminException('This is not a supported issuance job.');
    }
    if (json['application_id'] != inventrixApplicationId) {
      throw const AdminException('The job is for another application.');
    }
    final jobId = field<String>(json, 'job_id');
    final customerId = field<String>(json, 'customer_id');
    final customerName = field<String>(json, 'customer_name');
    switch (json['action']) {
      case 'issue':
        return IssuanceJob._(
          jobId: jobId,
          customerId: customerId,
          customerName: customerName,
          requestText: field<String>(json, 'request'),
          requestId: field<String>(json, 'request_id'),
          type:
              LicenseType.values.asNameMap()[json['license_type']] ??
              (throw const AdminException('Unknown licence type.')),
          platform:
              LicensePlatform.values.asNameMap()[json['platform']] ??
              (throw const AdminException('Unknown platform.')),
          withSupport: field<bool>(json, 'support'),
          replaces: json['replaces_license_id'] as String?,
        );
      case 'support':
        return IssuanceJob._(
          jobId: jobId,
          customerId: customerId,
          customerName: customerName,
          licenseId: field<String>(json, 'license_id'),
          supportMonths: field<int>(json, 'support_months'),
        );
      default:
        throw const AdminException('Unknown job action.');
    }
  }

  final String jobId;
  final String customerId;
  final String customerName;

  /// Set for an issue job.
  final String? requestText;
  final String? requestId;
  final LicenseType? type;
  final LicensePlatform? platform;
  final bool withSupport;
  final String? replaces;

  /// Set for a support job.
  final String? licenseId;
  final int? supportMonths;

  bool get isSupport => licenseId != null;
}

/// Checks a job without the passphrase and returns what signing it would do,
/// for the administrator to read before agreeing.
String describeJob(Issuer issuer, IssuanceJob job) {
  final done = issuer.vault.licenseForJob(job.jobId);
  if (done != null) {
    throw AdminException(
      'This job was already signed as $done. Use "export" to get the file.',
    );
  }
  if (job.isSupport) {
    final record = issuer.vault
        .readLedger()
        .where((r) => r['license_id'] == job.licenseId)
        .firstOrNull;
    if (record == null) {
      throw AdminException('No licence with ID ${job.licenseId}.');
    }
    if (record['customer_id'] != job.customerId) {
      throw const AdminException('That licence belongs to another customer.');
    }
    return 'Add ${job.supportMonths} months of support to ${job.licenseId}\n'
        'Customer: ${record['customer_name']} (${job.customerId})\n'
        'Panel name: ${job.customerName}';
  }
  final request = issuer.readRequest(job.requestText!);
  if (request.requestId != job.requestId || request.platform != job.platform) {
    throw const AdminException(
      'The job does not match its activation request.',
    );
  }
  return 'Issue a ${job.type!.name} licence'
      '${job.withSupport ? ' with support' : ''}\n'
      'Customer: ${request.customerName} ${request.customerContact}\n'
      'Panel name: ${job.customerName} (${job.customerId})\n'
      'Platform: ${request.platform.name}\n'
      'Device: ${request.fingerprint}\n'
      'Replaces: ${job.replaces ?? '-'}';
}

/// Signs what the job asks for and remembers the job, so that running the same
/// file twice can never add a second paid period.
Future<String> runJob(
  Issuer issuer,
  IssuanceJob job, {
  required String passphrase,
  bool approveTrialReset = false,
  bool additionalSeat = false,
}) async {
  describeJob(issuer, job);
  final file = job.isSupport
      ? await issuer.renewSupport(
          licenseId: job.licenseId!,
          months: job.supportMonths!,
          passphrase: passphrase,
        )
      : await issuer.issue(
          requestText: job.requestText!,
          type: job.type!,
          customerId: job.customerId,
          withSupport: job.withSupport,
          replaces: job.replaces,
          approveTrialReset: approveTrialReset,
          additionalSeat: additionalSeat,
          passphrase: passphrase,
        );
  issuer.vault.log('job_processed', {
    'job_id': job.jobId,
    'license_id': issuer.vault.readLedger().last['license_id'],
  });
  return file;
}
