import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/database/migration_safety.dart';

/// The "database" is a text file holding its schema version and content.
void main() {
  late Directory folder;
  late String path;

  void prepare(String content) {
    folder = Directory.systemTemp.createTempSync('migration');
    final made = folder;
    addTearDown(() => made.deleteSync(recursive: true));
    path = '${folder.path}/db';
    File(path).writeAsStringSync(content);
  }

  MigrationSafety safety() => MigrationSafety(
    path: path,
    targetVersion: 3,
    readVersion: () async =>
        int.parse(File(path).readAsStringSync().split(':').first),
  );

  String read(String file) => File(file).readAsStringSync();

  test('no copy when there is nothing to upgrade', () async {
    for (final content in ['3:x', '0:x']) {
      prepare(content);
      final guard = safety();
      await guard.preserve();
      expect(File(guard.pending).existsSync(), isFalse);
    }
  });

  test('a failed upgrade is undone', () async {
    prepare('2:data');
    File('$path-wal').writeAsStringSync('log');
    final guard = safety();
    await guard.preserve();
    File(path).writeAsStringSync('2:half');
    File('$path-wal').deleteSync();
    await guard.rollback();
    expect(read(path), '2:data');
    expect(read('$path-wal'), 'log');
  });

  test('a successful upgrade keeps the previous database', () async {
    prepare('2:data');
    final guard = safety();
    await guard.preserve();
    File(path).writeAsStringSync('3:new');
    await guard.commit();
    expect(read(guard.previous), '2:data');
    expect(File(guard.pending).existsSync(), isFalse);
    await guard.rollback();
    expect(read(path), '3:new');
  });

  test('a killed upgrade restarts from the copy', () async {
    prepare('2:data');
    await safety().preserve();
    File(path).writeAsStringSync('2:half');
    final guard = safety();
    await guard.preserve();
    expect(read(path), '2:data');
    expect(read(guard.pending), '2:data');
  });

  test('a kill after the upgrade does not undo it', () async {
    prepare('2:data');
    await safety().preserve();
    File(path).writeAsStringSync('3:new');
    final guard = safety();
    await guard.preserve();
    expect(read(path), '3:new');
    expect(read(guard.previous), '2:data');
  });
}
