import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

/// Public Firebase client settings, given at build time. Not secrets.
final class FirebaseSettings {
  /// Creates settings.
  const FirebaseSettings({
    required this.apiKey,
    required this.appId,
    required this.projectId,
    required this.messagingSenderId,
  });

  /// The values passed with `--dart-define`.
  static const FirebaseSettings environment = FirebaseSettings(
    apiKey: String.fromEnvironment('INVENTRIX_FIREBASE_API_KEY'),
    appId: String.fromEnvironment('INVENTRIX_FIREBASE_APP_ID'),
    projectId: String.fromEnvironment('INVENTRIX_FIREBASE_PROJECT_ID'),
    messagingSenderId: String.fromEnvironment('INVENTRIX_FIREBASE_SENDER_ID'),
  );

  /// Web API key of the project.
  final String apiKey;

  /// Android app ID in the project.
  final String appId;

  /// Project ID.
  final String projectId;

  /// Project number. Required by the SDK; messaging itself is not used.
  final String messagingSenderId;

  /// Whether every value is present.
  bool get isComplete =>
      apiKey.isNotEmpty &&
      appId.isNotEmpty &&
      projectId.isNotEmpty &&
      messagingSenderId.isNotEmpty;
}

/// Starts Firebase and App Check on Android. Returns `false`, and never
/// throws, when it is not configured, not supported or fails: the app works
/// fully without it. Do not await this before showing the app.
///
/// Windows does not use the SDK (FlutterFire on Windows is not supported for
/// production).
Future<bool> initializeFirebase({
  FirebaseSettings settings = FirebaseSettings.environment,
  TargetPlatform? platform,
  Duration timeout = const Duration(seconds: 10),
  Future<void> Function(FirebaseSettings settings)? start,
}) async {
  if (kIsWeb ||
      (platform ?? defaultTargetPlatform) != TargetPlatform.android ||
      !settings.isComplete) {
    return false;
  }
  try {
    await (start ?? _start)(settings).timeout(timeout);
    return true;
  } on Object catch (error, stackTrace) {
    Logger('firebase').warning('Firebase unavailable', error, stackTrace);
    return false;
  }
}

Future<void> _start(FirebaseSettings settings) async {
  await Firebase.initializeApp(
    options: FirebaseOptions(
      apiKey: settings.apiKey,
      appId: settings.appId,
      projectId: settings.projectId,
      messagingSenderId: settings.messagingSenderId,
    ),
  );
  await FirebaseAppCheck.instance.activate(
    providerAndroid: kReleaseMode
        ? const AndroidPlayIntegrityProvider()
        : const AndroidDebugProvider(),
  );
}
