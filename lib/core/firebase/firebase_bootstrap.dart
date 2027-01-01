import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:inventrix/firebase_options.dart';
import 'package:logging/logging.dart';

/// The options of this build, `null` if Firebase was not configured for the
/// running platform. These values identify the project; they are not secrets.
FirebaseOptions? configuredFirebaseOptions([
  FirebaseOptions Function()? options,
]) {
  try {
    return (options ?? () => DefaultFirebaseOptions.currentPlatform)();
  } on UnsupportedError {
    return null;
  }
}

Future<bool>? _starting;

/// Starts Firebase once. A failed start is tried again on the next call.
Future<bool> ensureFirebase() async {
  final started = await (_starting ??= initializeFirebase());
  if (!started) {
    _starting = null;
  }
  return started;
}

/// Starts Firebase and App Check on Android. Returns `false`, and never
/// throws, when it is not configured, not supported or fails: the app works
/// fully without it. Do not await this before showing the app.
///
/// Windows does not use the SDK (FlutterFire on Windows is not supported for
/// production).
Future<bool> initializeFirebase({
  TargetPlatform? platform,
  FirebaseOptions Function()? options,
  Duration timeout = const Duration(seconds: 10),
  Future<void> Function(FirebaseOptions options)? start,
}) async {
  if (kIsWeb || (platform ?? defaultTargetPlatform) != TargetPlatform.android) {
    return false;
  }
  try {
    final found = configuredFirebaseOptions(options);
    if (found == null) {
      return false;
    }
    await (start ?? _start)(found).timeout(timeout);
    return true;
  } on Object catch (error, stackTrace) {
    Logger('firebase').warning('Firebase unavailable', error, stackTrace);
    return false;
  }
}

Future<void> _start(FirebaseOptions options) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: options);
  }
  await FirebaseAppCheck.instance.activate(
    providerAndroid: kReleaseMode
        ? const AndroidPlayIntegrityProvider()
        : const AndroidDebugProvider(),
  );
}
