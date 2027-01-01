import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:inventrix/features/updates/domain/update_ports.dart';

/// Reads published records with the Firebase SDK (Android). Read-only.
final class FirestoreSdkSource implements ReleaseRecordSource {
  /// Creates the source. [ready] starts Firebase and answers whether it did.
  const FirestoreSdkSource({required this.ready, required this.configured});

  /// Initializes Firebase once.
  final Future<bool> Function() ready;

  /// Whether this build has Firebase options.
  final bool Function() configured;

  @override
  Future<List<String>> releaseManifests(String platform, String channel) =>
      _query('baseReleases', 'signedManifest', platform, channel);

  @override
  Future<String?> updatePolicy(String platform, String channel) async {
    final found = await _query(
      'baseUpdatePolicies',
      'signedPolicy',
      platform,
      channel,
    );
    return found.isEmpty ? null : found.first;
  }

  Future<List<String>> _query(
    String collection,
    String fieldName,
    String platform,
    String channel,
  ) async {
    if (!await ready()) {
      throw UpdateSourceException(
        'Firebase is unavailable.',
        configured: configured(),
      );
    }
    try {
      final result = await FirebaseFirestore.instance
          .collection(collection)
          .where('status', isEqualTo: 'published')
          .where('platform', isEqualTo: platform)
          .where('channel', isEqualTo: channel)
          // An offline cache must not pass for a current answer.
          .get(const GetOptions(source: Source.server));
      return [
        for (final document in result.docs)
          switch (document.data()[fieldName]) {
            final String value => value,
            _ => '',
          },
      ];
    } on Object catch (error) {
      throw UpdateSourceException('$error');
    }
  }
}
