import 'dart:io';

/// Keeps a copy of the database from before a schema upgrade, so that a failed
/// or interrupted upgrade can be undone instead of leaving half-converted
/// data. The database must be closed during every call.
final class MigrationSafety {
  /// Creates the guard. [readVersion] returns the schema version of the file.
  MigrationSafety({
    required this.path,
    required this.targetVersion,
    required Future<int> Function() readVersion,
  }) : _readVersion = readVersion;

  /// The live database file.
  final String path;

  /// Schema version of this build.
  final int targetVersion;

  final Future<int> Function() _readVersion;

  static const List<String> _suffixes = ['', '-wal', '-journal'];

  /// The copy made for an upgrade that has not finished.
  String get pending => '$path.before-upgrade';

  /// The database from before the last successful upgrade.
  String get previous => '$path.previous-version';

  /// Whether an upgrade is protected by a copy right now.
  bool get active => _active;
  bool _active = false;

  /// Call before opening the database. Throws, so that nothing is upgraded,
  /// if the copy cannot be made.
  Future<void> preserve() async {
    if (!await File(path).exists()) {
      return;
    }
    var version = await _readVersion();
    if (await File(pending).exists()) {
      if (version < targetVersion) {
        // The app was killed during an upgrade: start again from the copy.
        _active = true;
        await rollback();
        version = await _readVersion();
      } else {
        _active = true;
        await commit();
        return;
      }
    }
    if (version == 0 || version >= targetVersion) {
      return;
    }
    // Companions first: the main file's presence marks a complete copy.
    for (final suffix in _suffixes.reversed) {
      final source = File('$path$suffix');
      final target = '$pending$suffix';
      if (await File(target).exists()) {
        await File(target).delete();
      }
      if (await source.exists()) {
        await source.copy('$target.tmp');
        await File('$target.tmp').rename(target);
      }
    }
    _active = true;
  }

  /// The upgrade worked: keep the old file as the previous version.
  Future<void> commit() async {
    if (!_active) {
      return;
    }
    _active = false;
    for (final suffix in _suffixes) {
      final old = File('$previous$suffix');
      if (await old.exists()) {
        await old.delete();
      }
      final copy = File('$pending$suffix');
      if (await copy.exists()) {
        await copy.rename(old.path);
      }
    }
  }

  /// The upgrade failed: put the old file back. The copy stays until an
  /// upgrade succeeds.
  Future<void> rollback() async {
    if (!_active) {
      return;
    }
    for (final suffix in [..._suffixes, '-shm']) {
      final live = File('$path$suffix');
      if (await live.exists()) {
        await live.delete();
      }
    }
    for (final suffix in _suffixes.reversed) {
      final copy = File('$pending$suffix');
      if (await copy.exists()) {
        await copy.copy('$path$suffix');
      }
    }
  }
}
