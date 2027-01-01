import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:inventrix/features/updates/domain/update_ports.dart';

/// Reads published records over the Firestore REST API, without signing in.
/// Used on Windows, where the Firebase SDK is not supported for production.
final class FirestoreRestSource implements ReleaseRecordSource {
  /// Creates the source. [settings] throws when Firebase is not configured.
  FirestoreRestSource({
    required ({String projectId, String apiKey}) Function() settings,
    Uri? baseUrl,
    Duration timeout = const Duration(seconds: 6),
  }) : _settings = settings,
       _baseUrl = baseUrl ?? Uri.parse('https://firestore.googleapis.com'),
       _timeout = timeout;

  static const int _maximumBytes = 8 * 1024 * 1024;

  final ({String projectId, String apiKey}) Function() _settings;
  final Uri _baseUrl;
  final Duration _timeout;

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
    final ({String projectId, String apiKey}) settings;
    try {
      settings = _settings();
    } on Object catch (error) {
      throw UpdateSourceException('$error', configured: false);
    }
    Map<String, Object?> equals(String name, String value) => {
      'fieldFilter': {
        'field': {'fieldPath': name},
        'op': 'EQUAL',
        'value': {'stringValue': value},
      },
    };
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      return await () async {
        final request = await client.postUrl(
          _baseUrl.resolve(
            '/v1/projects/${Uri.encodeComponent(settings.projectId)}'
            '/databases/(default)/documents:runQuery',
          ),
        );
        request.followRedirects = false;
        request.headers
          ..contentType = ContentType.json
          ..set('x-goog-api-key', settings.apiKey);
        request.add(
          utf8.encode(
            jsonEncode({
              'structuredQuery': {
                'from': [
                  {'collectionId': collection},
                ],
                'where': {
                  'compositeFilter': {
                    'op': 'AND',
                    'filters': [
                      equals('status', 'published'),
                      equals('platform', platform),
                      equals('channel', channel),
                    ],
                  },
                },
              },
            }),
          ),
        );
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          throw UpdateSourceException('HTTP ${response.statusCode}');
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
          if (bytes.length > _maximumBytes) {
            throw const UpdateSourceException('The answer is too large.');
          }
        }
        return _values(utf8.decode(bytes), fieldName);
      }().timeout(_timeout);
    } on UpdateSourceException {
      rethrow;
    } on Object catch (error) {
      throw UpdateSourceException('$error');
    } finally {
      client.close(force: true);
    }
  }

  /// A record without the field yields an empty text, which fails to verify.
  static List<String> _values(String body, String fieldName) {
    final rows = jsonDecode(body) as List<Object?>;
    return [
      for (final row in rows)
        if ((row! as Map<String, Object?>)['document']
            case final Map<String, Object?> document)
          switch (document['fields']) {
            final Map<String, Object?> fields => switch (fields[fieldName]) {
              {'stringValue': final String value} => value,
              _ => '',
            },
            _ => '',
          },
    ];
  }
}
