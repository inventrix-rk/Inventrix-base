import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/pos/domain/services/scan_code_resolver.dart';
import 'package:inventrix/features/pos/domain/usecases/lookup_scanned_product.dart';

import '../../support/pos_fixture.dart';

void main() {
  late PosFixture f;
  setUp(() => f = PosFixture());

  group('LookupScannedProduct with a quantity', () {
    test('a plain code asks for 1', () async {
      await f.addPosProduct(sku: 'APPLE');
      final r = await f.lookup('APPLE');
      expect((r.valueOrNull! as ScanFound).quantity.milli, 1000);
    });

    test('APPLE@0.5 finds the product and asks for half', () async {
      final apple = await f.addPosProduct(sku: 'APPLE');
      final r = await f.lookup('APPLE@0.5');
      final found = r.valueOrNull! as ScanFound;
      expect(found.product.id, apple.id);
      expect(found.quantity.milli, 500);
    });

    test('the code part is matched like a normal scan', () async {
      final apple = await f.addPosProduct(sku: 'APPLE');
      final r = await f.lookup('apple@0.25');
      final found = r.valueOrNull! as ScanFound;
      expect(found.product.id, apple.id);
      expect(found.quantity.milli, 250);
    });

    test('works with a barcode number too', () async {
      final soap = await f.addPosProduct(barcode: '8901234567890');
      final r = await f.lookup(
        '8901234567890@2',
        format: ScanFormat.code128,
      );
      final found = r.valueOrNull! as ScanFound;
      expect(found.product.id, soap.id);
      expect(found.quantity.milli, 2000);
    });

    test('an unknown code reports only the code part', () async {
      final r = await f.lookup('NOPE@2');
      expect(r.valueOrNull, const ScanNotFound('NOPE'));
    });
  });
}