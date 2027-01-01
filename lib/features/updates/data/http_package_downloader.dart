import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:inventrix/features/updates/domain/update_installer.dart';
import 'package:license_core/license_core.dart';

/// Only GitHub and its asset servers, over HTTPS.
bool isGitHubDownload(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    (uri.host == 'github.com' || uri.host.endsWith('.githubusercontent.com'));

/// Downloads into a private folder, resuming a partial file, and accepts the
/// result only if size and SHA-256 match the signed manifest.
final class HttpPackageDownloader implements PackageDownloader {
  /// Creates the downloader.
  HttpPackageDownloader({
    required Future<Directory> Function() directory,
    bool Function(Uri) allow = isGitHubDownload,
    Duration stallTimeout = const Duration(seconds: 30),
  }) : _directory = directory,
       _allow = allow,
       _stallTimeout = stallTimeout;

  final Future<Directory> Function() _directory;
  final bool Function(Uri) _allow;
  final Duration _stallTimeout;

  static const int _maximumRedirects = 5;

  @override
  Future<String> download(
    ReleaseManifest release, {
    required DownloadCancel cancel,
    required void Function(int received) onProgress,
    required void Function() onVerifying,
  }) async {
    final address = Uri.tryParse(release.downloadUrl ?? '');
    final extension = release.fileName.split('.').last.toLowerCase();
    if (address == null ||
        !_allow(address) ||
        !(extension == 'apk' || extension == 'zip')) {
      throw const DownloadException(DownloadProblem.refused);
    }
    try {
      final folder = Directory(
        '${(await _directory()).path}${Platform.pathSeparator}packages',
      );
      await folder.create(recursive: true);
      // Named by the signed hash, never by anything from the network.
      final target = File(
        '${folder.path}${Platform.pathSeparator}${release.sha256}.$extension',
      );
      final part = File('${target.path}.part');
      await _removeOthers(folder, {target.path, part.path});

      if (await target.exists()) {
        onVerifying();
        if (await _matches(target, release)) {
          return target.path;
        }
        await target.delete();
      }
      var have = await part.exists() ? await part.length() : 0;
      if (have > release.sizeBytes) {
        await part.delete();
        have = 0;
      }
      if (have < release.sizeBytes) {
        await _fetch(
          address,
          part,
          have,
          release.sizeBytes,
          cancel,
          onProgress,
        );
      }
      onVerifying();
      if (!await _matches(part, release)) {
        await part.delete();
        throw const DownloadException(DownloadProblem.mismatch);
      }
      await part.rename(target.path);
      return target.path;
    } on DownloadException {
      rethrow;
    } on FileSystemException {
      throw const DownloadException(DownloadProblem.storage);
    } on Object {
      throw DownloadException(
        cancel.cancelled ? DownloadProblem.cancelled : DownloadProblem.network,
      );
    }
  }

  Future<void> _fetch(
    Uri address,
    File part,
    int have,
    int size,
    DownloadCancel cancel,
    void Function(int received) onProgress,
  ) async {
    final client = HttpClient()..connectionTimeout = _stallTimeout;
    cancel.abort = () => client.close(force: true);
    try {
      var url = address;
      HttpClientResponse? response;
      for (var hop = 0; hop <= _maximumRedirects; hop++) {
        if (cancel.cancelled) {
          throw const DownloadException(DownloadProblem.cancelled);
        }
        final request = await client.getUrl(url);
        request.followRedirects = false;
        if (have > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        }
        final answer = await request.close().timeout(_stallTimeout);
        if (!answer.isRedirect) {
          response = answer;
          break;
        }
        final next = answer.headers.value(HttpHeaders.locationHeader);
        await answer.drain<void>();
        url = url.resolve(next ?? '');
        if (next == null || !_allow(url)) {
          throw const DownloadException(DownloadProblem.refused);
        }
      }
      if (response == null) {
        throw const DownloadException(DownloadProblem.refused);
      }
      var received = have;
      final FileMode mode;
      if (response.statusCode == HttpStatus.partialContent &&
          have > 0 &&
          (response.headers.value(HttpHeaders.contentRangeHeader) ?? '')
              .startsWith('bytes $have-')) {
        mode = FileMode.append;
      } else if (response.statusCode == HttpStatus.ok) {
        mode = FileMode.write;
        received = 0;
      } else {
        if (have > 0) {
          await part.delete();
        }
        throw const DownloadException(DownloadProblem.network);
      }
      final file = await part.open(mode: mode);
      var tooLarge = false;
      try {
        await for (final chunk in response.timeout(_stallTimeout)) {
          if (cancel.cancelled) {
            throw const DownloadException(DownloadProblem.cancelled);
          }
          received += chunk.length;
          if (received > size) {
            tooLarge = true;
            break;
          }
          await file.writeFrom(chunk);
          onProgress(received);
        }
      } finally {
        await file.close();
      }
      if (tooLarge) {
        await part.delete();
        throw const DownloadException(DownloadProblem.mismatch);
      }
      if (cancel.cancelled) {
        throw const DownloadException(DownloadProblem.cancelled);
      }
      if (received < size) {
        // Kept, so the next attempt continues from here.
        throw const DownloadException(DownloadProblem.network);
      }
    } finally {
      cancel.abort = null;
      client.close(force: true);
    }
  }

  static Future<bool> _matches(File file, ReleaseManifest release) async =>
      await file.length() == release.sizeBytes &&
      (await sha256.bind(file.openRead()).first).toString() == release.sha256;

  static Future<void> _removeOthers(Directory folder, Set<String> keep) async {
    await for (final entry in folder.list()) {
      if (entry is File && !keep.contains(entry.path)) {
        try {
          await entry.delete();
        } on FileSystemException {
          // In use; removed another time.
        }
      }
    }
  }
}
