import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/core/firebase/firebase_bootstrap.dart';

const _options = FirebaseOptions(
  apiKey: 'k',
  appId: 'a',
  projectId: 'p',
  messagingSenderId: '1',
);

void main() {
  Future<bool> run({
    FirebaseOptions Function()? options,
    TargetPlatform platform = TargetPlatform.android,
    Future<void> Function(FirebaseOptions)? start,
  }) => initializeFirebase(
    options: options ?? () => _options,
    platform: platform,
    timeout: const Duration(milliseconds: 20),
    start: start ?? (_) async {},
  );

  test('starts only on configured Android', () async {
    expect(await run(), isTrue);
    expect(await run(platform: TargetPlatform.windows), isFalse);
    expect(await run(options: () => throw UnsupportedError('none')), isFalse);
  });

  test('a failure or a hang never reaches the caller', () async {
    expect(await run(start: (_) async => throw StateError('offline')), isFalse);
    expect(await run(start: (_) => Completer<void>().future), isFalse);
  });
}
