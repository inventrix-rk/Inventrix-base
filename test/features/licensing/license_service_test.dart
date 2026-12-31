import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/services/clock.dart';
import 'package:inventrix/core/utils/write_statement.dart';
import 'package:inventrix/features/licensing/domain/repositories/licensing_ports.dart';
import 'package:inventrix/features/licensing/domain/services/license_service.dart';
import 'package:license_core/license_core.dart';

final _seed = List<int>.filled(32, 3);
final _key = Uint8List.fromList([1, 2, 3]);

final class _Clock implements Clock {
  DateTime time = DateTime.utc(2027, 1, 10);
  @override
  DateTime now() => time;
}

final class _Device implements DeviceIdentityProvider {
  @override
  Future<DeviceIdentity> identity() async =>
      DeviceIdentity(publicKey: _key, hardwareBacked: true, hardwareHint: 'h');
  @override
  Future<Uint8List> sign(Uint8List data) async => Uint8List(64);
}

final class _Store implements LicenseStateStore {
  String? text;
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String value) async => text = value;
}

Future<String> _file(
  _Clock clock, {
  LicenseType type = LicenseType.monthly,
  DateTime? issuedAt,
}) {
  final at = issuedAt ?? clock.time;
  return signEnvelope(
    context: licenseContext,
    keyId: 'k',
    privateKeySeed: _seed,
    payload: License(
      licenseId: 'L',
      customerId: 'C',
      customerName: 'Shop',
      type: type,
      platform: LicensePlatform.windows,
      devicePublicKeyHash: sha256Hex(_key),
      issuedAt: at,
      startsAt: at,
      expiresAt: expiryFor(type, at),
      supportStart: null,
      supportEnd: null,
      signingKeyId: 'k',
    ).toJson(),
  );
}

void main() {
  late _Clock clock;
  late _Store store;

  Future<LicenseService> service() async {
    final created = LicenseService(
      devices: _Device(),
      store: store,
      keys: KeyRing({'k': await publicKeyOf(_seed)}),
      platform: LicensePlatform.windows,
      clock: clock,
    );
    await created.load();
    return created;
  }

  void reset() {
    clock = _Clock();
    store = _Store();
  }

  test('starts unlicensed, activates, survives a restart', () async {
    reset();
    final first = await service();
    expect(first.current.problem, LicenseProblem.notActivated);
    await first.activate(await _file(clock));
    expect(first.current.canWrite, isTrue);
    expect((await service()).current.canWrite, isTrue);
  });

  test(
    'expiry applies while running and a clock change cannot undo it',
    () async {
      reset();
      final running = await service();
      await running.activate(await _file(clock));
      clock.time = DateTime.utc(2027, 3);
      await running.refresh();
      expect(running.current.mode, AccessMode.readOnly);
      clock.time = DateTime.utc(2027, 1, 11);
      expect((await service()).current.mode, AccessMode.readOnly);
    },
  );

  test('a new licence recovers from a clock once set too far ahead', () async {
    reset();
    final running = await service();
    await running.activate(await _file(clock));
    clock.time = DateTime.utc(2035);
    await running.refresh();
    clock.time = DateTime.utc(2027, 1, 20);
    expect(running.current.problem, LicenseProblem.clockRolledBack);
    await running.activate(await _file(clock));
    expect(running.current.canWrite, isTrue);
  });

  test('an older licence does not replace a newer one', () async {
    reset();
    final running = await service();
    final old = await _file(clock, type: LicenseType.yearly);
    clock.time = DateTime.utc(2027, 2);
    await running.activate(await _file(clock, type: LicenseType.lifetime));
    await expectLater(
      running.activate(old),
      throwsA(isA<LicenseFormatException>()),
    );
    expect(running.current.license!.type, LicenseType.lifetime);
  });

  test('a damaged stored state is not trusted', () async {
    reset();
    store.text = '{"license":"junk","last_seen":null}';
    expect((await service()).current.problem, LicenseProblem.invalidLicense);
  });

  test('only business writes are guarded', () {
    for (final sql in [
      'INSERT INTO "sales_invoices" ("id") VALUES (?)',
      'INSERT OR REPLACE INTO products VALUES (?)',
      '  update `customers` set name = ?',
      'DELETE FROM expenses',
      'WITH x AS (SELECT 1) UPDATE payments SET a = 1',
    ]) {
      expect(changesBusinessData(sql), isTrue, reason: sql);
    }
    for (final sql in [
      'SELECT * FROM products',
      'INSERT INTO app_settings VALUES (?)',
      'INSERT INTO "audit_events" VALUES (?)',
      'INSERT INTO backup_history VALUES (?)',
      'PRAGMA foreign_keys = ON',
      'CREATE TABLE products (id TEXT)',
    ]) {
      expect(changesBusinessData(sql), isFalse, reason: sql);
    }
  });
}
