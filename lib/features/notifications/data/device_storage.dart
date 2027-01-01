import 'dart:io';

import 'package:flutter/services.dart';

/// Free space on the drive holding [path], or `null` when it cannot be told.
Future<int?> freeBytes(
  String path, {
  bool? windows,
  String powershell = 'powershell.exe',
}) async {
  try {
    if (windows ?? Platform.isWindows) {
      // The path travels in the environment, never inside the command.
      final result = await Process.run(
        powershell,
        [
          '-NoProfile',
          '-NonInteractive',
          if (Platform.isWindows) ...['-WindowStyle', 'Hidden'],
          '-Command',
          r'[System.IO.DriveInfo]::new($env:INVENTRIX_PATH).AvailableFreeSpace',
        ],
        environment: {'INVENTRIX_PATH': path},
      );
      return result.exitCode == 0
          ? int.tryParse('${result.stdout}'.trim())
          : null;
    }
    if (Platform.isAndroid) {
      return await const MethodChannel(
        'com.rk.inventrix/installer',
      ).invokeMethod<int>('freeBytes', {'path': path});
    }
  } on Object {
    // Unknown space never raises a warning.
  }
  return null;
}
