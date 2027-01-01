/// Read access to published release records. Everything returned is untrusted
/// text until its signature has been verified.
abstract interface class ReleaseRecordSource {
  /// Signed manifests of the published releases of one platform and channel.
  Future<List<String>> releaseManifests(String platform, String channel);

  /// The published signed policy, `null` if there is none.
  Future<String?> updatePolicy(String platform, String channel);
}

/// Records could not be read.
final class UpdateSourceException implements Exception {
  /// Creates the error.
  const UpdateSourceException(this.message, {this.configured = true});

  /// Technical reason, for the log.
  final String message;

  /// `false` when this build has no Firebase configuration at all.
  final bool configured;

  @override
  String toString() => 'UpdateSourceException: $message';
}

/// Keeps the last records read, for offline starts.
abstract interface class UpdateCache {
  /// The stored text, `null` if nothing was stored.
  Future<String?> read();

  /// Replaces the stored text.
  Future<void> write(String text);
}
