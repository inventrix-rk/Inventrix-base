import 'dart:convert';

import 'package:license_core/license_core.dart';

import 'device_signature.dart';
import 'vault.dart';

/// Issues licences and keeps the ledger's rules: one active licence per device,
/// no silent second trial, no silent device migration.
final class Issuer {
  Issuer(this.vault, {DateTime Function()? now})
    : _now = now ?? (() => DateTime.now().toUtc());

  final Vault vault;
  final DateTime Function() _now;

  /// Verifies a request file, including the device's proof of possession.
  ActivationRequest readRequest(String text) {
    final decoded = ActivationRequest.decode(text);
    final request = decoded.request;
    if (request.applicationId != inventrixApplicationId) {
      throw const AdminException('The request is for another application.');
    }
    if (!verifyDeviceSignature(
      spki: request.devicePublicKey,
      data: request.signedBytes,
      signature: decoded.signature,
    )) {
      throw const AdminException('The request signature is not valid.');
    }
    return request;
  }

  Future<String> issue({
    required String requestText,
    required LicenseType type,
    required String customerId,
    required bool withSupport,
    required String passphrase,
    String? replaces,
    bool approveTrialReset = false,
    bool additionalSeat = false,
  }) async {
    final request = readRequest(requestText);
    final ledger = vault.readLedger();
    final now = _now();
    final hash = request.fingerprint;

    bool sameDevice(Map<String, Object?> r) =>
        r['device_public_key_hash'] == hash ||
        (request.hardwareHint.isNotEmpty &&
            r['hardware_hint'] == request.hardwareHint);

    if (type == LicenseType.trial) {
      if (withSupport) {
        throw const AdminException('A trial has no paid support.');
      }
      if (!approveTrialReset && ledger.any(sameDevice)) {
        throw const AdminException(
          'This device was licensed before. A new trial needs '
          '--approve-trial-reset.',
        );
      }
    }

    final replaced = replaces == null ? null : _find(ledger, replaces);
    if (replaced != null && replaced['customer_id'] != customerId) {
      throw const AdminException('That licence belongs to another customer.');
    }
    bool live(Map<String, Object?> r) {
      final end = r['expires_at'] as String?;
      return r['state'] == 'active' &&
          (end == null || DateTime.parse(end).isAfter(now));
    }

    final current = ledger
        .where((r) => r['state'] == 'active' && sameDevice(r))
        .lastOrNull;
    if (current != null && current['customer_id'] != customerId) {
      throw const AdminException('This device is registered to someone else.');
    }
    final elsewhere = ledger.any(
      (r) =>
          live(r) &&
          r['customer_id'] == customerId &&
          !sameDevice(r) &&
          r['license_id'] != replaces,
    );
    if (elsewhere && replaced == null && !additionalSeat) {
      throw const AdminException(
        'This customer has a licence on another device. Use --replaces <id> '
        'to move it, or --additional-seat for a separately paid licence.',
      );
    }
    // A reinstall creates a new device key. That is a reissue, not a renewal,
    // and must not add a paid period.
    if (replaced == null &&
        current != null &&
        current['device_public_key_hash'] != hash &&
        current['type'] != LicenseType.trial.name &&
        live(current)) {
      throw AdminException(
        'This device has a new key (reinstall?). Reissue with '
        '--replaces ${current['license_id']}.',
      );
    }

    final previousRecord = replaced ?? current;
    final previous = previousRecord == null ? null : _license(previousRecord);

    // Replacement or reissue: the same paid dates on a new key.
    if (replaced != null) {
      if (replaced['state'] != 'active') {
        throw const AdminException('That licence was already replaced.');
      }
      if (type != previous!.type || withSupport) {
        throw const AdminException(
          'A replacement keeps the plan and support. Renew separately.',
        );
      }
    }

    // Never trade a running paid licence for something shorter by mistake.
    if (replaced == null &&
        current != null &&
        live(current) &&
        previous != null &&
        previous.type != LicenseType.trial) {
      if (type == LicenseType.trial) {
        throw const AdminException('This device already has a paid licence.');
      }
      if (previous.type == LicenseType.lifetime &&
          type != LicenseType.lifetime) {
        throw const AdminException(
          'This device has a lifetime licence. Use "support" to add support.',
        );
      }
    }

    bool periodic(LicenseType t) =>
        t == LicenseType.monthly || t == LicenseType.yearly;

    var expires = expiryFor(type, now);
    // Renewing early keeps the days already paid for.
    final oldEnd = previous?.expiresAt;
    if (replaced != null) {
      expires = previous!.expiresAt;
    } else if (previous != null &&
        periodic(previous.type) &&
        periodic(type) &&
        oldEnd != null &&
        oldEnd.isAfter(now)) {
      expires = addMonths(oldEnd, type == LicenseType.monthly ? 1 : 12);
    }

    var supportStart = previous?.supportStart;
    var supportEnd = previous?.supportEnd;
    if (withSupport) {
      final running = supportEnd != null && supportEnd.isAfter(now);
      supportStart = running ? supportStart : now;
      supportEnd = addMonths(
        running ? supportEnd : now,
        type == LicenseType.monthly ? 1 : 12,
      );
    }

    return _sign(
      ledger: ledger,
      passphrase: passphrase,
      license: License(
        licenseId: randomId('LIC'),
        customerId: customerId,
        customerName: request.customerName,
        type: type,
        platform: request.platform,
        devicePublicKeyHash: hash,
        issuedAt: now,
        startsAt: now,
        expiresAt: expires,
        supportStart: supportStart,
        supportEnd: supportEnd,
        signingKeyId: vault.activeKeyId,
        replacesLicenseId: previous?.licenseId,
      ),
      hardwareHint: request.hardwareHint,
      retire: {
        if (current != null) current['license_id']! as String: 'superseded',
        ?replaces: 'replaced',
      },
    );
  }

  /// Sells or renews support without touching the software licence.
  Future<String> renewSupport({
    required String licenseId,
    required int months,
    required String passphrase,
  }) async {
    final ledger = vault.readLedger();
    final record = _find(ledger, licenseId);
    if (record['state'] != 'active') {
      throw const AdminException('Only an active licence can get support.');
    }
    final old = _license(record);
    if (old.type == LicenseType.trial || months < 1) {
      throw const AdminException('Support cannot be added to this licence.');
    }
    final now = _now();
    final running = old.supportEnd != null && old.supportEnd!.isAfter(now);
    return _sign(
      ledger: ledger,
      passphrase: passphrase,
      hardwareHint: record['hardware_hint']! as String,
      retire: {licenseId: 'superseded'},
      license: License(
        licenseId: randomId('LIC'),
        customerId: old.customerId,
        customerName: old.customerName,
        type: old.type,
        platform: old.platform,
        devicePublicKeyHash: old.devicePublicKeyHash,
        issuedAt: now,
        startsAt: old.startsAt,
        expiresAt: old.expiresAt,
        supportStart: running ? old.supportStart : now,
        supportEnd: addMonths(running ? old.supportEnd! : now, months),
        signingKeyId: vault.activeKeyId,
        replacesLicenseId: licenseId,
      ),
    );
  }

  /// The signed file of an existing licence, for a customer who lost it.
  String export(String licenseId) =>
      _find(vault.readLedger(), licenseId)['file']! as String;

  Future<String> signRelease(
    ReleaseManifest manifest,
    String passphrase,
  ) async {
    final file = await signEnvelope(
      payload: manifest.toJson(),
      context: releaseContext,
      keyId: vault.activeKeyId,
      privateKeySeed: await vault.privateSeed(passphrase),
    );
    vault.log('release_signed', {
      'release_id': manifest.releaseId,
      'sha256': manifest.sha256,
    });
    return file;
  }

  Map<String, Object?> _find(List<Map<String, Object?>> ledger, String id) =>
      ledger.where((r) => r['license_id'] == id).firstOrNull ??
      (throw AdminException('No licence with ID $id.'));

  License _license(Map<String, Object?> record) {
    final outer = decodeObject(record['file']! as String, 'licence');
    return License.fromJson(
      decodeObject(
        utf8.decode(base64.decode(outer['payload']! as String)),
        'licence',
      ),
    );
  }

  Future<String> _sign({
    required List<Map<String, Object?>> ledger,
    required License license,
    required String passphrase,
    required String hardwareHint,
    required Map<String, String> retire,
  }) async {
    final file = await signEnvelope(
      payload: license.toJson(),
      context: licenseContext,
      keyId: license.signingKeyId,
      privateKeySeed: await vault.privateSeed(passphrase),
    );
    for (final record in ledger) {
      final state = retire[record['license_id']];
      if (state != null) {
        record['state'] = state;
      }
    }
    ledger.add({
      'license_id': license.licenseId,
      'customer_id': license.customerId,
      'customer_name': license.customerName,
      'type': license.type.name,
      'device_public_key_hash': license.devicePublicKeyHash,
      'hardware_hint': hardwareHint,
      'expires_at': formatUtc(license.expiresAt),
      'support_end': formatUtc(license.supportEnd),
      'state': 'active',
      'file': file,
    });
    vault
      ..writeLedger(ledger)
      ..log('license_issued', {
        'license_id': license.licenseId,
        'customer_id': license.customerId,
        'type': license.type.name,
        'retired': retire,
      });
    return file;
  }
}
