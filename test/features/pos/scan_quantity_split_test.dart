import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/pos/domain/services/scan_code_resolver.dart';

void main() {
  group('ScanCodeResolver.splitQuantity', () {
    test('Apple@0.5 gives code Apple and half a unit', () {
      final r = ScanCodeResolver.splitQuantity('Apple@0.5');
      expect(r, isNotNull);
      expect(r!.code, 'Apple');
      expect(r.quantity.milli, 500);
    });

    test('whole numbers and quarters work', () {
      expect(ScanCodeResolver.splitQuantity('Apple@1')!.quantity.milli, 1000);
      expect(
        ScanCodeResolver.splitQuantity('Apple@0.25')!.quantity.milli,
        250,
      );
    });

    test('codes that already contain a dash are kept whole', () {
      final r = ScanCodeResolver.splitQuantity('SKU-001@0.25');
      expect(r!.code, 'SKU-001');
      expect(r.quantity.milli, 250);
    });

    test('spaces around the scan are ignored', () {
      expect(ScanCodeResolver.splitQuantity('  Apple@0.5  ')!.code, 'Apple');
    });

    test('text without @ is not a quantity scan', () {
      expect(ScanCodeResolver.splitQuantity('Apple'), isNull);
    });

    test('missing code or missing quantity is rejected', () {
      expect(ScanCodeResolver.splitQuantity('@0.5'), isNull);
      expect(ScanCodeResolver.splitQuantity('Apple@'), isNull);
    });

    test('bad quantities are rejected', () {
      expect(ScanCodeResolver.splitQuantity('Apple@abc'), isNull);
      expect(ScanCodeResolver.splitQuantity('Apple@0'), isNull);
      expect(ScanCodeResolver.splitQuantity('Apple@-1'), isNull);
      expect(ScanCodeResolver.splitQuantity('Apple@1.2345'), isNull);
    });

    test('a second @ is not accepted', () {
      expect(ScanCodeResolver.splitQuantity('Apple@0.5@2'), isNull);
    });
  });
}