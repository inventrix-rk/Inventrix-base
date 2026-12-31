import 'canonical_json.dart';

/// The application every licence and release must name.
const String inventrixApplicationId = 'com.rk.inventrix';

/// Version of the licence payload written by this code.
const int licenseSchemaVersion = 1;

/// The four plans. Every plan unlocks every feature.
enum LicenseType { trial, monthly, yearly, lifetime }

/// Platforms a licence can be bound to.
enum LicensePlatform { android, windows }

/// The signed contents of a licence file.
final class License {
  License({
    required this.licenseId,
    required this.customerId,
    required this.customerName,
    required this.type,
    required this.platform,
    required this.devicePublicKeyHash,
    required this.issuedAt,
    required this.startsAt,
    required this.expiresAt,
    required this.supportStart,
    required this.supportEnd,
    required this.signingKeyId,
    this.replacesLicenseId,
    this.applicationId = inventrixApplicationId,
  }) {
    if ((type == LicenseType.lifetime) != (expiresAt == null)) {
      throw const LicenseFormatException(
        'Only a lifetime licence may be without an expiry date.',
      );
    }
    if (expiresAt != null && !expiresAt!.isAfter(startsAt)) {
      throw const LicenseFormatException('The licence period is empty.');
    }
    if ((supportStart == null) != (supportEnd == null) ||
        (supportEnd != null && !supportEnd!.isAfter(supportStart!))) {
      throw const LicenseFormatException('The support period is invalid.');
    }
  }

  factory License.fromJson(Map<String, Object?> json) {
    if (field<int>(json, 'schema_version') != licenseSchemaVersion) {
      throw const LicenseFormatException(
        'This licence needs a newer version of Inventrix.',
      );
    }
    final features = field<List<Object?>>(json, 'features');
    if (features.length != 1 || features.first != 'all') {
      throw const LicenseFormatException('Unsupported feature list.');
    }
    if (field<String>(json, 'license_status') != 'active') {
      throw const LicenseFormatException('This licence is not active.');
    }
    if (field<int>(json, 'maximum_device_count') != 1) {
      throw const LicenseFormatException('Unsupported device count.');
    }
    final supportStart = parseUtc(
      json['support_start_date'],
      'support_start_date',
    );
    final supportEnd = parseUtc(json['support_end_date'], 'support_end_date');
    if (field<bool>(json, 'update_entitlement') != (supportEnd != null)) {
      throw const LicenseFormatException('Update entitlement is inconsistent.');
    }
    return License(
      licenseId: field<String>(json, 'license_id'),
      customerId: field<String>(json, 'customer_id'),
      customerName: field<String>(json, 'customer_name'),
      applicationId: field<String>(json, 'application_id'),
      type:
          LicenseType.values.asNameMap()[json['license_type']] ??
          (throw const LicenseFormatException('Unknown licence type.')),
      platform:
          LicensePlatform.values.asNameMap()[json['platform_scope']] ??
          (throw const LicenseFormatException('Unknown platform.')),
      devicePublicKeyHash: field<String>(json, 'device_public_key_hash'),
      issuedAt:
          parseUtc(json['issued_at'], 'issued_at') ??
          (throw const LicenseFormatException('Missing issue date.')),
      startsAt:
          parseUtc(json['starts_at'], 'starts_at') ??
          (throw const LicenseFormatException('Missing start date.')),
      expiresAt: parseUtc(json['expires_at'], 'expires_at'),
      supportStart: supportStart,
      supportEnd: supportEnd,
      signingKeyId: field<String>(json, 'signing_key_id'),
      replacesLicenseId: json['replaces_license_id'] as String?,
    );
  }

  final String licenseId;
  final String customerId;
  final String customerName;
  final String applicationId;
  final LicenseType type;
  final LicensePlatform platform;
  final String devicePublicKeyHash;
  final DateTime issuedAt;
  final DateTime startsAt;

  /// `null` means permanent; only lifetime licences.
  final DateTime? expiresAt;

  /// Support and updates are a separate entitlement; `null` when never bought.
  final DateTime? supportStart;
  final DateTime? supportEnd;
  final String signingKeyId;
  final String? replacesLicenseId;

  Map<String, Object?> toJson() => {
    'schema_version': licenseSchemaVersion,
    'license_id': licenseId,
    'customer_id': customerId,
    'customer_name': customerName,
    'application_id': applicationId,
    'license_type': type.name,
    'platform_scope': platform.name,
    'device_public_key_hash': devicePublicKeyHash,
    'maximum_device_count': 1,
    'issued_at': formatUtc(issuedAt),
    'starts_at': formatUtc(startsAt),
    'expires_at': formatUtc(expiresAt),
    'support_start_date': formatUtc(supportStart),
    'support_end_date': formatUtc(supportEnd),
    'update_entitlement': supportEnd != null,
    'features': ['all'],
    'signing_key_id': signingKeyId,
    'license_status': 'active',
    'replaces_license_id': replacesLicenseId,
  };
}

/// Adds calendar months, clamping to the last day (31 Jan + 1 = 28/29 Feb).
DateTime addMonths(DateTime from, int months) {
  final utc = from.toUtc();
  final target = DateTime.utc(utc.year, utc.month + months);
  final lastDay = DateTime.utc(target.year, target.month + 1, 0).day;
  return DateTime.utc(
    target.year,
    target.month,
    utc.day > lastDay ? lastDay : utc.day,
    utc.hour,
    utc.minute,
    utc.second,
  );
}

/// End of a software licence period starting at [start].
DateTime? expiryFor(LicenseType type, DateTime start) => switch (type) {
  LicenseType.trial => start.toUtc().add(const Duration(days: 14)),
  LicenseType.monthly => addMonths(start, 1),
  LicenseType.yearly => addMonths(start, 12),
  LicenseType.lifetime => null,
};
