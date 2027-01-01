import 'dart:io';

import 'package:inventrix/features/updates/domain/update_ports.dart';

/// Keeps a small text, such as the signed records, in one file, away from the database and licence.
final class FileUpdateCache implements UpdateCache {
  /// Creates the cache inside [directory].
  const FileUpdateCache(this.directory, {this.name = 'updates.json'});

  /// File name inside the folder.
  final String name;

  /// The folder that holds the file.
  final Future<Directory> Function() directory;

  Future<File> _file() async =>
      File('${(await directory()).path}${Platform.pathSeparator}$name');

  @override
  Future<String?> read() async {
    final file = await _file();
    if (!file.existsSync() || file.lengthSync() > 8 * 1024 * 1024) {
      return null;
    }
    return file.readAsString();
  }

  @override
  Future<void> write(String text) async {
    final file = await _file();
    final next = File('${file.path}.tmp');
    await next.writeAsString(text, flush: true);
    await next.rename(file.path);
  }
}
