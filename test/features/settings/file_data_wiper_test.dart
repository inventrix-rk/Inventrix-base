import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/settings/data/services/file_data_wiper.dart';

void main() {
  late Directory root;
  late FileDataWiper wiper;
  const uuid = '1b4e28ba-2fa1-41d2-883f-0016d3cca427';

  File file(String name) => File('${root.path}/$name');

  void create(Iterable<String> names) {
    for (final name in names) {
      file(name)
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
    }
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('wipe_');
    wiper = FileDataWiper(documents: root, databaseFileName: 'shop.sqlite');
  });

  tearDown(() => root.deleteSync(recursive: true));

  const ours = [
    'shop.sqlite',
    'shop.sqlite-wal',
    'shop.sqlite.previous-version',
    'shop.sqlite.plaintext-old',
    'restore_journal.json',
    'backups/inventrix_backup_20270101_101010.ivxbak',
    'backups/inventrix_safety_20270101_101010_2.ivxbak',
    'exports/Inventrix_Audit_Export_20270101_101010_abc123.zip',
    'attachments/1700000000000_$uuid.pdf',
    'product_images/logo_1700000000000_$uuid.png',
    'restore_staging/restore_ab/database.sqlite',
  ];

  // Someone's own files, as found in a Windows Documents folder.
  const theirs = [
    'letter.docx',
    'other.sqlite',
    'backups/family-photos.zip',
    'exports/tax return.pdf',
    'attachments/scan.pdf',
    'product_images/holiday.jpg',
    'restore_staging/notes.txt',
  ];

  test('removes the data and nothing else', () async {
    create([...ours, ...theirs]);
    await wiper.wipe();
    for (final name in ours) {
      expect(file(name).existsSync(), isFalse, reason: name);
    }
    for (final name in theirs) {
      expect(file(name).existsSync(), isTrue, reason: name);
    }
    expect(await wiper.pending, isFalse);
  });

  test('removes folders that become empty', () async {
    create(ours);
    await wiper.wipe();
    expect(root.listSync(), isEmpty);
  });

  test('works on an app that has no data', () async {
    await wiper.wipe();
    expect(root.listSync(), isEmpty);
  });

  test('a cut-off wipe is recognised and finished', () async {
    create(['shop.sqlite.delete-all', 'shop.sqlite.plaintext-old']);
    expect(await wiper.pending, isTrue);
    await wiper.wipe();
    expect(root.listSync(), isEmpty);
  });
}
