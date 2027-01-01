import 'dart:async';
import 'dart:convert';

import 'package:inventrix/features/updates/domain/update_ports.dart';
import 'package:license_core/license_core.dart';

/// How the last look for updates went.
enum UpdateCheck {
  /// No attempt has finished yet.
  notChecked,

  /// The records are current.
  current,

  /// The records could not be read; any shown come from an earlier check.
  failed,

  /// This build cannot check for updates.
  notConfigured,
}

/// Reads, verifies and remembers published releases.
///
/// Only signed content is used or stored. Nothing here can change the licence
/// or business data, and a failed check never requires anything of the user.
final class UpdateService {
  /// Creates the service. [license] is read every time [status] is.
  UpdateService({
    required ReleaseRecordSource source,
    required UpdateCache cache,
    required KeyRing keys,
    required LicensePlatform platform,
    required License? Function() license,
    required String installedVersion,
    required int installedBuild,
    String channel = 'stable',
    Duration timeout = const Duration(seconds: 8),
  }) : _source = source,
       _cache = cache,
       _keys = keys,
       _platform = platform,
       _license = license,
       _installedVersion = installedVersion,
       _installedBuild = installedBuild,
       // A beta build also follows stable releases.
       _channels = channel == 'beta'
           ? const ['stable', 'beta']
           : const ['stable'],
       _timeout = timeout;

  final ReleaseRecordSource _source;
  final UpdateCache _cache;
  final KeyRing _keys;
  final LicensePlatform _platform;
  final License? Function() _license;
  final String _installedVersion;
  final int _installedBuild;
  final List<String> _channels;
  final Duration _timeout;

  final StreamController<void> _changes = StreamController<void>.broadcast();
  final Map<String, ReleaseManifest> _releases = {};
  final Map<String, List<String>> _releaseFiles = {};
  final Map<String, UpdatePolicy> _policies = {};
  final Map<String, String> _policyFiles = {};

  /// Newest policy date ever accepted per channel: older ones are replays,
  /// also after the current one was withdrawn.
  final Map<String, DateTime> _policySeen = {};
  String? _announced;
  Future<void>? _loaded;
  Future<void>? _running;
  UpdateCheck _check = UpdateCheck.notChecked;
  int _rejected = 0;

  /// Fires when [status] or [check] may have changed.
  Stream<void> get changes => _changes.stream;

  /// Outcome of the last attempt.
  UpdateCheck get check => _check;

  /// Records dropped by the last successful check because they did not verify.
  int get rejectedRecords => _rejected;

  /// What the verified records mean right now.
  UpdateStatus get status => evaluateUpdate(
    releases: _releases.values,
    policies: _policies.values,
    installedVersion: _installedVersion,
    installedBuild: _installedBuild,
    license: _license(),
  );

  /// Reads the stored records. Never throws.
  Future<void> load() => _loaded ??= _load();

  /// Looks for releases. Calls made while one is running share it. Never
  /// throws.
  Future<void> refresh() =>
      _running ??= _refresh().whenComplete(() => _running = null);

  /// `true` once per offered release, so it is announced only once.
  Future<bool> claimAnnouncement() async {
    await load();
    final release = status.available;
    if (release == null || release.releaseId == _announced) {
      return false;
    }
    _announced = release.releaseId;
    await _save();
    return true;
  }

  Future<void> _refresh() async {
    await load();
    try {
      final fetched = await Future.wait([
        for (final channel in _channels) _fetch(channel),
      ]).timeout(_timeout);
      var rejected = 0;
      for (final result in fetched) {
        rejected += await _accept(result);
      }
      _rejected = rejected;
      _check = UpdateCheck.current;
      await _save();
    } on UpdateSourceException catch (error) {
      _check = error.configured
          ? UpdateCheck.failed
          : UpdateCheck.notConfigured;
    } on Object {
      _check = UpdateCheck.failed;
    }
    _changes.add(null);
  }

  Future<({String channel, List<String> releases, String? policy})> _fetch(
    String channel,
  ) async {
    final releases = _source.releaseManifests(_platform.name, channel);
    final policy = _source.updatePolicy(_platform.name, channel);
    final both = await Future.wait<Object?>([releases, policy]);
    return (
      channel: channel,
      releases: both[0]! as List<String>,
      policy: both[1] as String?,
    );
  }

  /// Replaces what is known about a channel. Returns how many were rejected.
  Future<int> _accept(
    ({String channel, List<String> releases, String? policy}) result,
  ) async {
    final channel = result.channel;
    var rejected = 0;
    final releases = <String, ReleaseManifest>{};
    final files = <String>[];
    for (final file in result.releases) {
      try {
        final release = await openCheckedRelease(
          _keys,
          file,
          _platform,
          channel,
        );
        releases[release.releaseId] = release;
        files.add(file);
      } on Object {
        rejected++;
      }
    }
    _releases
      ..removeWhere((_, r) => r.channel == channel)
      ..addAll(releases);
    _releaseFiles[channel] = files;

    final file = result.policy;
    if (file == null) {
      _policies.remove(channel);
      _policyFiles.remove(channel);
    } else if (!await _acceptPolicy(channel, file)) {
      // The one already held stays.
      rejected++;
    }
    return rejected;
  }

  Future<bool> _acceptPolicy(String channel, String file) async {
    try {
      final policy = await openCheckedPolicy(_keys, file, _platform, channel);
      final seen = _policySeen[channel];
      if (seen != null && policy.issuedAt.isBefore(seen)) {
        return false;
      }
      _policySeen[channel] = policy.issuedAt;
      _policies[channel] = policy;
      _policyFiles[channel] = file;
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _load() async {
    try {
      final text = await _cache.read();
      if (text == null) {
        return;
      }
      final json = decodeObject(text, 'update cache');
      _announced = json['announced'] as String?;
      final channels = field<Map<String, Object?>>(json, 'channels');
      for (final channel in _channels) {
        final entry = channels[channel] as Map<String, Object?>?;
        if (entry == null) {
          continue;
        }
        final seen = parseUtc(entry['policy_seen'], 'policy_seen');
        if (seen != null) {
          _policySeen[channel] = seen;
        }
        // Verified again: the file on disk is not trusted either.
        await _accept((
          channel: channel,
          releases: (entry['releases']! as List<Object?>).cast<String>(),
          policy: entry['policy'] as String?,
        ));
      }
    } on Object {
      // A damaged cache is only a lost cache; the next check rewrites it.
    }
    _changes.add(null);
  }

  Future<void> _save() async {
    try {
      await _cache.write(
        jsonEncode({
          'announced': _announced,
          'channels': {
            for (final channel in _channels)
              channel: {
                'releases': _releaseFiles[channel] ?? const <String>[],
                'policy': _policyFiles[channel],
                'policy_seen': formatUtc(_policySeen[channel]),
              },
          },
        }),
      );
    } on Object {
      // Kept in memory; written again after the next check.
    }
  }
}
