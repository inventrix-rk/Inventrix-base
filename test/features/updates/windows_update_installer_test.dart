import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/updates/data/windows_update_installer.dart';
import 'package:license_core/license_core.dart';

/// Runs the real updater script. Needs PowerShell: always on Windows, and
/// elsewhere when `INVENTRIX_PWSH` names one.
void main() {
  final powershell =
      Platform.environment['INVENTRIX_PWSH'] ??
      (Platform.isWindows ? 'powershell.exe' : null);
  if (powershell == null) {
    test('updater script (needs PowerShell)', () {});
    return;
  }

  late Directory root;
  late Directory app;
  late Directory updates;
  final sep = Platform.pathSeparator;
  // Stands in for inventrix.exe: a harmless program that exits at once.
  final exeName = Platform.isWindows ? 'where.exe' : 'true';
  final realExe = Platform.isWindows
      ? '${Platform.environment['SystemRoot']}\\System32\\where.exe'
      : '/bin/true';

  void prepare() {
    // A space and an apostrophe, as in real user names.
    root = Directory.systemTemp.createTempSync("it's an update ");
    addTearDown(() => root.deleteSync(recursive: true));
    app = Directory('${root.path}${sep}app')..createSync();
    updates = Directory('${root.path}${sep}updates')..createSync();
    File(realExe).copySync('${app.path}$sep$exeName');
    File('${app.path}${sep}old.txt').writeAsStringSync('old');
    File('${app.path}${sep}kept.txt').writeAsStringSync('mine');
  }

  /// A ZIP built by PowerShell from [entries] (name to content).
  Future<File> zip(Map<String, String> entries) async {
    final target = '${root.path}${sep}package.zip';
    final lines = [
      'Add-Type -AssemblyName System.IO.Compression',
      'Add-Type -AssemblyName System.IO.Compression.FileSystem',
      "\$z=[IO.Compression.ZipFile]::Open('${_q(target)}','Create')",
      for (final MapEntry(:key, :value) in entries.entries)
        key == exeName
            ? "[void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile(\$z,'${_q(realExe)}','$key')"
            : "\$w=New-Object IO.StreamWriter(\$z.CreateEntry('$key').Open());"
                  "\$w.Write('$value');\$w.Dispose()",
      r'$z.Dispose()',
    ];
    final made = await Process.run(powershell, [
      '-NoProfile',
      '-Command',
      lines.join(';'),
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    return File(target);
  }

  /// Installs [package] the way the app does and waits for the script.
  Future<String> run(File package, {String? hash}) async {
    final installer = WindowsUpdateInstaller(
      directory: () async => updates,
      closeApp: () async {},
      executable: '${app.path}$sep$exeName',
      // No such process: the app has already closed.
      processId: 999999,
      powershell: powershell,
    );
    await installer.install(
      ReleaseManifest(
        releaseId: 'r',
        version: '2.0.0',
        platform: LicensePlatform.windows,
        buildNumber: 2,
        fileName: 'Inventrix.zip',
        sizeBytes: package.lengthSync(),
        sha256: hash ?? sha256.convert(package.readAsBytesSync()).toString(),
        minimumSupportedVersion: '1.0.0',
        releasedAt: DateTime.utc(2027),
        notes: '',
        channel: 'stable',
      ),
      package.path,
    );
    final result = File('${updates.path}${sep}update-result.txt');
    for (var i = 0; i < 600 && !result.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    return result.readAsStringSync().trim();
  }

  String read(String name) => File('${app.path}$sep$name').readAsStringSync();

  test('replaces the program and leaves other files alone', () async {
    prepare();
    final package = await zip({
      exeName: '',
      'old.txt': 'new',
      'data/added.txt': 'added',
    });
    expect(await run(package), 'ok|');
    expect(read('old.txt'), 'new');
    expect(read('data${sep}added.txt'), 'added');
    expect(read('kept.txt'), 'mine');
    expect(Directory('${app.path}$sep.update-previous').existsSync(), isFalse);
  });

  test('a different file is refused', () async {
    prepare();
    final package = await zip({exeName: '', 'old.txt': 'new'});
    expect(await run(package, hash: 'a' * 64), startsWith('failed|'));
    expect(read('old.txt'), 'old');
  });

  test('a path outside the folder is refused', () async {
    prepare();
    final package = await zip({exeName: '', '../escape.txt': 'x'});
    expect(await run(package), contains('unsafe'));
    expect(File('${root.path}${sep}escape.txt').existsSync(), isFalse);
    expect(read('old.txt'), 'old');
  });

  test('a failure half way puts the old files back', () async {
    prepare();
    // "blocked" is a file, so a folder of that name cannot be created.
    File('${app.path}${sep}blocked').writeAsStringSync('file');
    final package = await zip({
      exeName: '',
      'old.txt': 'new',
      'blocked/inside.txt': 'x',
    });
    expect(await run(package), startsWith('failed|'));
    expect(read('old.txt'), 'old');
    expect(read('blocked'), 'file');
    expect(File('${app.path}$sep$exeName').existsSync(), isTrue);
  });

  test('a script changed on disk is not run', () async {
    prepare();
    final script = File('${updates.path}${sep}update.ps1')
      ..writeAsStringSync("Set-Content -LiteralPath 'x' -Value 'y'");
    final done = await Process.run(powershell, [
      '-NoProfile',
      '-Command',
      updateCommand(script: script.path, arguments: const {}),
    ], workingDirectory: root.path);
    expect(done.exitCode, 3);
    expect(File('${root.path}${sep}x').existsSync(), isFalse);
  });

  test('the command quotes paths and pins the script', () {
    final command = updateCommand(
      script: "C:\\Users\\O'Brien\\update.ps1",
      arguments: const {'Package': "a'b"},
    );
    expect(command, contains("'C:\\Users\\O''Brien\\update.ps1'"));
    expect(command, contains("-Package 'a''b'"));
    expect(command, contains('-SelfHash'));
    expect(command.contains('"'), isFalse);
  });
}

String _q(String value) => value.replaceAll("'", "''");
