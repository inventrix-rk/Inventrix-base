import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/updates/data/file_update_cache.dart';
import 'package:inventrix/features/updates/data/firestore_rest_source.dart';
import 'package:inventrix/features/updates/domain/update_ports.dart';

void main() {
  Future<(FirestoreRestSource, List<Object?>)> serve(
    int status,
    String body,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <Object?>[];
    server.listen((request) async {
      seen
        ..add(request.uri.path)
        ..add(request.headers.value('x-goog-api-key'))
        ..add(jsonDecode(await utf8.decodeStream(request)));
      request.response.statusCode = status;
      request.response.write(body);
      await request.response.close();
    });
    final source = FirestoreRestSource(
      settings: () => (projectId: 'demo', apiKey: 'public-key'),
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    return (source, seen);
  }

  test('asks for published records only and reads the signed field', () async {
    final (source, seen) = await serve(
      200,
      jsonEncode([
        {
          'document': {
            'fields': {
              'signedManifest': {'stringValue': 'signed'},
              'version': {'stringValue': '9.9.9'},
            },
          },
        },
        {
          'document': {'fields': <String, Object?>{}},
        },
        {'readTime': '2027-01-01T00:00:00Z'},
      ]),
    );
    expect(await source.releaseManifests('windows', 'stable'), ['signed', '']);
    expect(seen[0], '/v1/projects/demo/databases/(default)/documents:runQuery');
    expect(seen[1], 'public-key');
    final sent = jsonEncode(seen[2]);
    expect(sent, contains('"baseReleases"'));
    expect(sent, contains('"published"'));
    expect(sent, contains('"windows"'));
    expect(sent, contains('"stable"'));
  });

  test('no policy is not an error', () async {
    final (source, _) = await serve(200, '[{"readTime":"x"}]');
    expect(await source.updatePolicy('windows', 'stable'), isNull);
  });

  test('refusals and nonsense become source errors', () async {
    for (final (status, body) in [(403, '{}'), (200, '<html>')]) {
      final (source, _) = await serve(status, body);
      await expectLater(
        source.releaseManifests('windows', 'stable'),
        throwsA(isA<UpdateSourceException>()),
      );
    }
  });

  test('a build without configuration says so', () async {
    final source = FirestoreRestSource(
      settings: () => throw UnsupportedError('none'),
    );
    await expectLater(
      source.releaseManifests('windows', 'stable'),
      throwsA(
        isA<UpdateSourceException>().having(
          (e) => e.configured,
          'configured',
          isFalse,
        ),
      ),
    );
  });

  test('the cache file is replaced and read back', () async {
    final folder = Directory.systemTemp.createTempSync('updates');
    addTearDown(() => folder.deleteSync(recursive: true));
    final cache = FileUpdateCache(() async => folder);
    expect(await cache.read(), isNull);
    await cache.write('one');
    await cache.write('two');
    expect(await cache.read(), 'two');
  });
}
