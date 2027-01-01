import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/constants/app_constants.dart';

void main() {
  test('the default app version matches pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(AppConstants.appVersion, line.split(':')[1].split('+').first.trim());
  });

  test('the default build number matches pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect('${AppConstants.buildNumber}', line.split('+').last.trim());
  });
}
