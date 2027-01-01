import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:inventrix/features/updates/data/windows_update_script.dart';
import 'package:inventrix/features/updates/domain/update_installer.dart';
import 'package:license_core/license_core.dart';

/// Replaces a portable Windows installation with the verified release ZIP.
///
/// A PowerShell process waits for the app to close, checks the ZIP again,
/// swaps the program files (putting the old ones back if anything fails) and
/// starts the app. It asks for administrator rights only if the folder needs
/// them. Business data is not in that folder and is never touched.
final class WindowsUpdateInstaller implements UpdateInstaller {
  /// Creates the installer.
  WindowsUpdateInstaller({
    required Future<Directory> Function() directory,
    required Future<void> Function() closeApp,
    String? executable,
    int? processId,
    String? powershell,
  }) : _directory = directory,
       _closeApp = closeApp,
       _executable = executable ?? Platform.resolvedExecutable,
       _processId = processId ?? pid,
       _powershell = powershell ?? _systemPowerShell();

  final Future<Directory> Function() _directory;
  final Future<void> Function() _closeApp;
  final String _executable;
  final int _processId;
  final String _powershell;

  static String _systemPowerShell() {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    return '$root\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
  }

  @override
  Stream<String> get failures => const Stream.empty();

  @override
  Future<void> openPermissionSettings() async {}

  Future<File> _result() async => File(
    '${(await _directory()).path}${Platform.pathSeparator}update-result.txt',
  );

  @override
  Future<InstallStart> install(
    ReleaseManifest release,
    String packagePath,
  ) async {
    final folder = await _directory();
    final script = File('${folder.path}${Platform.pathSeparator}update.ps1');
    await script.writeAsString(windowsUpdateScript, flush: true);
    final result = await _result();
    if (await result.exists()) {
      await result.delete();
    }
    final exe = File(_executable);
    await Process.start(_powershell, [
      '-NoProfile',
      '-NonInteractive',
      // Only Windows PowerShell knows this; tests also run it elsewhere.
      if (Platform.isWindows) ...['-WindowStyle', 'Hidden'],
      '-Command',
      updateCommand(
        script: script.path,
        arguments: {
          'AppPid': '$_processId',
          'Package': packagePath,
          'Sha256': release.sha256,
          'InstallDir': exe.parent.path,
          'Exe': exe.uri.pathSegments.last,
          'Result': result.path,
        },
      ),
    ], mode: ProcessStartMode.detached);
    await _closeApp();
    return InstallStart.closing;
  }

  @override
  Future<String?> takeLastFailure() async {
    try {
      final result = await _result();
      if (!await result.exists()) {
        return null;
      }
      final text = (await result.readAsString()).trim();
      await result.delete();
      // Written by Windows PowerShell as "code|message".
      final bar = text.indexOf('|');
      return bar < 0 || text.substring(0, bar).endsWith('ok')
          ? null
          : text.substring(bar + 1);
    } on Object {
      return null;
    }
  }
}

String _quote(String value) => "'${value.replaceAll("'", "''")}'";

/// The command given to PowerShell. It reads the script once and runs exactly
/// that text only if it is the one this app wrote, so a file swapped on disk
/// (also before an administrator prompt) is not executed.
String updateCommand({
  required String script,
  required Map<String, String> arguments,
}) {
  final hash = sha256.convert(utf8.encode(windowsUpdateScript)).toString();
  final passed = [
    for (final MapEntry(:key, :value) in arguments.entries)
      '-$key ${_quote(value)}',
  ].join(' ');
  return r'$t=[IO.File]::ReadAllText('
      '${_quote(script)});'
      r"$h=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create()"
      r".ComputeHash([Text.Encoding]::UTF8.GetBytes($t))).Replace('-','');"
      r"if($h -ne "
      "${_quote(hash)}){exit 3};"
      r'& ([scriptblock]::Create($t)) '
      '-Self ${_quote(script)} -SelfHash ${_quote(hash)} $passed';
}
