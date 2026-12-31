import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/firebase/firebase_bootstrap.dart';

const _settings = FirebaseSettings(
  apiKey: 'k',
  appId: 'a',
  projectId: 'p',
  messagingSenderId: '1',
);

void main() {
  Future<bool> run({
    FirebaseSettings settings = _settings,
    TargetPlatform platform = TargetPlatform.android,
    Future<void> Function(FirebaseSettings)? start,
  }) => initializeFirebase(
    settings: settings,
    platform: platform,
    timeout: const Duration(milliseconds: 20),
    start: start ?? (_) async {},
  );

  test('starts only on configured Android', () async {
    expect(await run(), isTrue);
    expect(await run(platform: TargetPlatform.windows), isFalse);
    const empty = FirebaseSettings(
      apiKey: '',
      appId: '',
      projectId: '',
      messagingSenderId: '',
    );
    expect(await run(settings: empty), isFalse);
  });

  test('a failure or a hang never reaches the caller', () async {
    expect(await run(start: (_) async => throw StateError('offline')), isFalse);
    expect(await run(start: (_) => Completer<void>().future), isFalse);
  });
}
