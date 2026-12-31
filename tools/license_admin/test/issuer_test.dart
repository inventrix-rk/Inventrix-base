import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:license_admin/device_signature.dart';
import 'package:license_admin/issuer.dart';
import 'package:license_admin/vault.dart';
import 'package:license_core/license_core.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

const _pass = 'correct horse battery';

/// A stand-in for the Keystore / CNG key.
final class _Device {
  _Device() {
    final random = FortunaRandom()
      ..seed(
        KeyParameter(
          Uint8List.fromList(
            List.generate(32, (_) => Random.secure().nextInt(256)),
          ),
        ),
      );
    final generator = ECKeyGenerator()
      ..init(
        ParametersWithRandom(
          ECKeyGeneratorParameters(ECDomainParameters('prime256v1')),
          random,
        ),
      );
    final pair = generator.generateKeyPair();
    _private = pair.privateKey;
    spki = [...p256SpkiPrefix, ...pair.publicKey.Q!.getEncoded(false)];
    _random = random;
  }

  late final ECPrivateKey _private;
  late final SecureRandom _random;
  late final List<int> spki;

  List<int> sign(List<int> data) {
    final signer = ECDSASigner(SHA256Digest())
      ..init(
        true,
        ParametersWithRandom(
          PrivateKeyParameter<ECPrivateKey>(_private),
          _random,
        ),
      );
    final s = signer.generateSignature(Uint8List.fromList(data)) as ECSignature;
    List<int> bytes(BigInt n) => [
      for (var i = 31; i >= 0; i--) ((n >> (8 * i)) & BigInt.from(255)).toInt(),
    ];
    return [...bytes(s.r), ...bytes(s.s)];
  }

  String request({String hint = 'h1'}) {
    final r = ActivationRequest(
      requestId: 'Q',
      appVersion: '1.0.1',
      platform: LicensePlatform.android,
      devicePublicKey: spki,
      hardwareBacked: true,
      hardwareHint: hint,
      requestedAt: DateTime.utc(2027),
      requestedPlan: LicenseType.trial,
      customerName: 'Shop',
      customerContact: '',
      replacesLicenseId: null,
    );
    return r.encode(sign(r.signedBytes));
  }
}

final _refused = throwsA(isA<AdminException>());

void main() {
  late Vault vault;
  var now = DateTime.utc(2027, 1, 10);
  late Issuer issuer;

  Future<License> issue(
    String request,
    LicenseType type, {
    bool support = false,
    String? replaces,
    bool reset = false,
  }) async {
    final file = await issuer.issue(
      requestText: request,
      type: type,
      customerId: 'C1',
      withSupport: support,
      replaces: replaces,
      approveTrialReset: reset,
      passphrase: _pass,
    );
    return KeyRing.parse(vault.publicKeys).openLicense(file);
  }

  Future<void> fresh() async {
    now = DateTime.utc(2027, 1, 10);
    vault = Vault(
      Directory.systemTemp.createTempSync('vault'),
      iterations: 1000,
    );
    await vault.createKey('k1', _pass);
    issuer = Issuer(vault, now: () => now);
  }

  test('a tampered request and a wrong passphrase are refused', () async {
    await fresh();
    final device = _Device();
    final tampered = device.request().replaceFirst('"Shop"', '"Shopp"');
    await expectLater(issue(tampered, LicenseType.trial), _refused);
    await expectLater(vault.privateSeed('wrong passphrase!'), _refused);
  });

  test('a reinstall cannot silently restart the trial', () async {
    await fresh();
    await issue(_Device().request(), LicenseType.trial);
    // New key after reinstall, same installation hint.
    final again = _Device().request();
    await expectLater(issue(again, LicenseType.trial), _refused);
    await issue(again, LicenseType.trial, reset: true);
  });

  test('a reinstall or replacement never adds a paid period', () async {
    await fresh();
    final first = await issue(_Device().request(), LicenseType.monthly);
    final again = _Device().request();
    await expectLater(issue(again, LicenseType.monthly), _refused);
    final reissued = await issue(
      again,
      LicenseType.monthly,
      replaces: first.licenseId,
    );
    expect(reissued.expiresAt, first.expiresAt);
  });

  test('device replacement needs approval and retires the old one', () async {
    await fresh();
    final old = await issue(_Device().request(), LicenseType.lifetime);
    final next = _Device().request(hint: 'h2');
    await expectLater(issue(next, LicenseType.lifetime), _refused);
    final moved = await issue(
      next,
      LicenseType.lifetime,
      replaces: old.licenseId,
    );
    expect(moved.replacesLicenseId, old.licenseId);
    expect(vault.readLedger().first['state'], 'replaced');
  });

  test('early renewal keeps paid days; support is separate', () async {
    await fresh();
    final device = _Device();
    final first = await issue(device.request(), LicenseType.monthly);
    expect(first.expiresAt, DateTime.utc(2027, 2, 10));
    expect(first.supportEnd, isNull);
    now = DateTime.utc(2027, 2, 1);
    final second = await issue(device.request(), LicenseType.monthly);
    expect(second.expiresAt, DateTime.utc(2027, 3, 10));
    final file = await issuer.renewSupport(
      licenseId: second.licenseId,
      months: 12,
      passphrase: _pass,
    );
    final supported = await KeyRing.parse(vault.publicKeys).openLicense(file);
    expect(supported.expiresAt, second.expiresAt);
    expect(supported.supportEnd, DateTime.utc(2028, 2, 1));
    expect(vault.auditIsIntact(), isTrue);
  });

  test('changing between monthly and yearly keeps paid days', () async {
    await fresh();
    final device = _Device();
    await issue(device.request(), LicenseType.yearly);
    now = DateTime.utc(2027, 2, 10);
    final monthly = await issue(device.request(), LicenseType.monthly);
    expect(monthly.expiresAt, DateTime.utc(2028, 2, 10));
    final yearly = await issue(device.request(), LicenseType.yearly);
    expect(yearly.expiresAt, DateTime.utc(2029, 2, 10));
  });

  test('a running paid licence is never downgraded', () async {
    await fresh();
    final device = _Device();
    await issue(device.request(), LicenseType.lifetime);
    await expectLater(issue(device.request(), LicenseType.monthly), _refused);
    await expectLater(
      issue(device.request(), LicenseType.trial, reset: true),
      _refused,
    );
    expect(vault.readLedger(), hasLength(1));
  });

  test('editing the audit log is detected', () async {
    await fresh();
    await issue(_Device().request(), LicenseType.yearly);
    final log = File('${vault.directory.path}/audit.log');
    log.writeAsStringSync(
      log.readAsStringSync().replaceFirst('key_created', 'key_removed'),
    );
    expect(vault.auditIsIntact(), isFalse);
  });
}
