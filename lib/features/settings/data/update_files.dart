import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/app_update.dart';

const _invalidFile = AppFailure(AppFailureKind.protocol, '安装包校验失败，请切换下载源后重试');
const _cancelled = AppFailure(AppFailureKind.cancelled, '下载已取消');

bool allowedUpdateRedirect(Uri from, Uri to) =>
    to.scheme == 'https' &&
    to.port == 443 &&
    to.userInfo.isEmpty &&
    !to.hasFragment &&
    (from.host == to.host ||
        to.host == 'release-assets.githubusercontent.com' ||
        to.host == 'objects.githubusercontent.com');

/// Keep the release digest pinned even if the download source changes.
final class GitHubUpdateFiles implements UpdateFiles {
  GitHubUpdateFiles({required this.cache, required this.handoff, this.fetch});

  final Future<Directory> Function() cache;
  final Future<String?> Function(UpdateAsset, String, bool) handoff;
  final Stream<List<int>> Function(Uri, RequestCancellation)? fetch;

  static Stream<List<int>> _fetch(
    Uri url,
    RequestCancellation cancellation,
  ) async* {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..autoUncompress = false;
    final remove = cancellation.onCancel(() => client.close(force: true));
    try {
      for (var redirects = 0; redirects <= 4; redirects++) {
        if (cancellation.isCancelled) throw _cancelled;
        final request = await client.getUrl(url);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, 'BiliSail-update');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.isRedirect) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          final next = location == null ? null : Uri.tryParse(location);
          if (next == null ||
              !allowedUpdateRedirect(url, url.resolveUri(next))) {
            break;
          }
          url = url.resolveUri(next);
          await response.listen(null).cancel();
          continue;
        }
        if (response.statusCode != 200) {
          throw AppFailure(
            AppFailureKind.network,
            '下载失败（HTTP ${response.statusCode}），可切换下载源重试',
          );
        }
        yield* response;
        return;
      }
      throw const AppFailure(AppFailureKind.protocol, '下载重定向异常，请切换下载源');
    } finally {
      remove();
      client.close(force: true);
    }
  }

  static Future<bool> _valid(File file, UpdateAsset asset) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() != asset.size) {
      return false;
    }
    final digest = await Isolate.run(() => sha256.bind(file.openRead()).first);
    return digest.toString() == asset.digest;
  }

  @override
  Future<String> download(
    UpdateAsset asset,
    String mirror,
    RequestCancellation cancellation,
    void Function(int bytes) onProgress,
  ) async {
    final url = AppUpdateLinks.viaMirror(asset.url, mirror);
    final root = await cache();
    final directory = Directory(p.join(root.path, 'app_updates'));
    if (await FileSystemEntity.isLink(directory.path)) throw _invalidFile;
    await directory.create(recursive: true);
    final file = File(p.join(directory.path, asset.name));
    if (await _valid(file, asset)) return file.path;
    // Only prune our own stale packages. An installer may still be reading one.
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is File && p.basename(entry.path).startsWith('BiliSail-')) {
        try {
          if (DateTime.now().difference(await entry.lastModified()).inDays >=
              2) {
            await entry.delete();
          }
        } on FileSystemException {
          // In use by another instance.
        }
      }
    }
    if (cancellation.isCancelled) throw _cancelled;
    final partial = await File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    ).create(exclusive: true);
    try {
      var received = 0;
      final chunks = (fetch ?? _fetch)(
        url,
        cancellation,
      ).timeout(const Duration(seconds: 45));
      final sink = await partial.open(mode: FileMode.write);
      try {
        await for (final chunk in chunks) {
          if (cancellation.isCancelled) throw _cancelled;
          received += chunk.length;
          if (received > asset.size) throw _invalidFile;
          await sink.writeFrom(chunk);
          onProgress(received);
        }
      } finally {
        await sink.close();
      }
      if (cancellation.isCancelled) throw _cancelled;
      if (received != asset.size || !await _valid(partial, asset)) {
        throw _invalidFile;
      }
      if (cancellation.isCancelled) throw _cancelled;
      return (await partial.rename(file.path)).path;
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  @override
  Future<String?> open(
    UpdateAsset asset,
    String path, {
    required bool save,
  }) async {
    final saveOnly = save || asset.saveOnly;
    var file = File(path);
    if (!saveOnly && asset.format == UpdateFormat.msix) {
      // MSIX can redirect LocalAppData writes to the package's LocalCache.
      // App Installer runs outside that view. Resolve the file handle before
      // rechecking the digest, but never follow a substituted leaf link.
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw _invalidFile;
      }
      try {
        file = File(await file.resolveSymbolicLinks());
      } on FileSystemException {
        throw const AppFailure(AppFailureKind.storage, '无法定位安装包，请另存后手动安装');
      }
      if (!p.equals(p.basename(file.path), asset.name)) throw _invalidFile;
    }
    if (!await _valid(file, asset)) throw _invalidFile;
    return handoff(asset, file.path, saveOnly);
  }
}
