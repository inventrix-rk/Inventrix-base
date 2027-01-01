import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventrix/features/updates/data/http_package_downloader.dart';
import 'package:inventrix/features/updates/domain/update_installer.dart';
import 'package:license_core/license_core.dart';

final _content = List<int>.generate(200000, (i) => i % 251);

void main() {
  late Directory folder;
  late HttpServer server;
  late List<String?> ranges;
  Future<void> Function(HttpRequest)? answer;

  Future<void> start() async {
    folder = Directory.systemTemp.createTempSync('download');
    ranges = [];
    answer = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await server.close(force: true);
      folder.deleteSync(recursive: true);
    });
    server.listen((request) async {
      ranges.add(request.headers.value('range'));
      try {
        if (answer != null) {
          await answer!(request);
          return;
        }
        final response = request.response;
        final from = int.tryParse(
          RegExp(r'bytes=(\d+)-').firstMatch(ranges.last ?? '')?[1] ?? '',
        );
        if (from != null) {
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            'content-range',
            'bytes $from-${_content.length - 1}/${_content.length}',
          );
        }
        response.add(_content.sublist(from ?? 0));
        await response.close();
      } on Object {
        // The client went away.
      }
    });
  }

  ReleaseManifest release({String path = '/file', String? hash}) =>
      ReleaseManifest(
        releaseId: '../../x',
        version: '2.0.0',
        platform: LicensePlatform.android,
        buildNumber: 2,
        fileName: 'Inventrix.apk',
        sizeBytes: _content.length,
        sha256: hash ?? sha256.convert(_content).toString(),
        minimumSupportedVersion: '1.0.0',
        releasedAt: DateTime.utc(2027),
        notes: '',
        channel: 'stable',
        downloadUrl: 'http://127.0.0.1:${server.port}$path',
      );

  HttpPackageDownloader downloader() => HttpPackageDownloader(
    directory: () async => folder,
    allow: (uri) => uri.host == '127.0.0.1',
    stallTimeout: const Duration(seconds: 2),
  );

  Future<String> get(
    ReleaseManifest r, {
    DownloadCancel? cancel,
    void Function(int)? onProgress,
  }) => downloader().download(
    r,
    cancel: cancel ?? DownloadCancel(),
    onProgress: onProgress ?? (_) {},
    onVerifying: () {},
  );

  Matcher problem(DownloadProblem p) =>
      throwsA(isA<DownloadException>().having((e) => e.problem, 'problem', p));

  File part(ReleaseManifest r) =>
      File('${folder.path}/packages/${r.sha256}.apk.part');

  test('stores a verified file under its hash and reuses it', () async {
    await start();
    final path = await get(release());
    expect(path.endsWith('${release().sha256}.apk'), isTrue);
    expect(File(path).readAsBytesSync(), _content);
    expect(await get(release()), path);
    expect(ranges.length, 1);
  });

  test('continues a partial file', () async {
    await start();
    part(release())
      ..createSync(recursive: true)
      ..writeAsBytesSync(_content.sublist(0, 5000));
    final path = await get(release());
    expect(ranges.single, 'bytes=5000-');
    expect(File(path).readAsBytesSync(), _content);
  });

  test('a cut connection keeps what arrived', () async {
    await start();
    answer = (request) async {
      request.response.add(_content.sublist(0, 1000));
      await request.response.close();
    };
    await expectLater(get(release()), problem(DownloadProblem.network));
    expect(part(release()).lengthSync(), 1000);
  });

  test('wrong content or extra bytes are deleted', () async {
    await start();
    final wrong = release(hash: 'b' * 64);
    await expectLater(get(wrong), problem(DownloadProblem.mismatch));
    expect(part(wrong).existsSync(), isFalse);
    answer = (request) async {
      request.response.add([..._content, 1]);
      await request.response.close();
    };
    await expectLater(get(release()), problem(DownloadProblem.mismatch));
    expect(part(release()).existsSync(), isFalse);
  });

  test('redirects are followed only to allowed hosts', () async {
    await start();
    answer = (request) async {
      if (request.uri.path == '/moved') {
        await request.response.redirect(
          Uri.parse('http://127.0.0.1:${server.port}/other'),
        );
      } else if (request.uri.path == '/evil') {
        await request.response.redirect(Uri.parse('http://example.com/x'));
      } else {
        request.response.add(_content);
        await request.response.close();
      }
    };
    await expectLater(
      get(release(path: '/evil')),
      problem(DownloadProblem.refused),
    );
    await get(release(path: '/moved'));
  });

  test('can be cancelled', () async {
    await start();
    final cancel = DownloadCancel();
    answer = (request) async {
      request.response
        ..bufferOutput = false
        ..contentLength = _content.length;
      request.response.add(_content.sublist(0, 1000));
      await request.response.flush();
    };
    await expectLater(
      get(release(), cancel: cancel, onProgress: (_) => cancel.cancel()),
      problem(DownloadProblem.cancelled),
    );
  });

  test('only GitHub addresses are accepted by default', () {
    expect(isGitHubDownload(Uri.parse('https://github.com/a')), isTrue);
    expect(
      isGitHubDownload(Uri.parse('https://x.githubusercontent.com/a')),
      isTrue,
    );
    for (final bad in [
      'http://github.com/a',
      'https://github.com.evil.com/a',
      'https://githubusercontent.com.evil.com/a',
      'https://u@github.com/a',
    ]) {
      expect(isGitHubDownload(Uri.parse(bad)), isFalse);
    }
  });
}
