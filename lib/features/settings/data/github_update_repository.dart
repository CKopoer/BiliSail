import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/app_update.dart';

typedef ReleaseFetcher = Future<String> Function(
  Uri url,
  RequestCancellation cancellation,
);

final class GitHubUpdateRepository implements AppUpdateRepository {
  GitHubUpdateRepository({
    required this.versionLoader,
    this.targetLoader,
    this.fetcher,
    this.timeout = const Duration(seconds: 12),
  });

  final Future<AppVersion> Function() versionLoader;
  final Future<UpdateTarget?> Function()? targetLoader;
  final ReleaseFetcher? fetcher;
  final Duration timeout;
  final Set<HttpClient> _clients = {};
  bool _closed = false;
  static const maxResponseBytes = 2 * 1024 * 1024;

  @override
  Future<AppVersion> installedVersion() => versionLoader();

  @override
  Future<AppRelease?> latestRelease(
    RequestCancellation cancellation, {
    bool includePrereleases = false,
    String mirror = '',
  }) async {
    _checkCancellation(cancellation);
    final url = AppUpdateLinks.viaMirror(AppUpdateLinks.releaseApi, mirror);
    final body = await (fetcher ?? _fetch)(url, cancellation);
    _checkCancellation(cancellation);
    final target = await targetLoader?.call();
    _checkCancellation(cancellation);
    return parseReleases(
      body,
      includePrereleases: includePrereleases,
      metadataMirror: mirror,
      target: target,
    );
  }

  void _checkCancellation(RequestCancellation cancellation) {
    if (_closed || cancellation.isCancelled) {
      throw const AppFailure(AppFailureKind.cancelled, '更新检查已取消');
    }
  }

  Future<String> _fetch(Uri url, RequestCancellation cancellation) async {
    // Dedicated public transport: no Bilibili Cookie, token, redirects or retry.
    final client = HttpClient()..connectionTimeout = timeout;
    _clients.add(client);
    final remove = cancellation.onCancel(() => client.close(force: true));
    try {
      return await (() async {
        final request = await client.getUrl(url);
        _checkCancellation(cancellation);
        request.followRedirects = false;
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'BiliSail-update-check',
        );
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/vnd.github+json',
        );
        request.headers.set('X-GitHub-Api-Version', '2026-03-10');
        final response = await request.close();
        final status = response.statusCode;
        if (status != 200) {
          final limited = status == 403 || status == 429;
          throw AppFailure(
            limited ? AppFailureKind.rateLimited : AppFailureKind.network,
            url != AppUpdateLinks.releaseApi
                ? '镜像无法获取版本信息（HTTP $status），请切换更新下载源'
                : limited
                ? 'GitHub 请求受限，请稍后重试'
                : '无法获取 GitHub 更新信息',
          );
        }
        if (response.contentLength > maxResponseBytes) {
          throw const AppFailure(AppFailureKind.protocol, '更新信息超过容量限制');
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          _checkCancellation(cancellation);
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw const AppFailure(AppFailureKind.protocol, '更新信息超过容量限制');
          }
          bytes.addAll(chunk);
        }
        return utf8.decode(bytes);
      })().timeout(timeout);
    } on AppFailure {
      rethrow;
    } on TimeoutException {
      _checkCancellation(cancellation);
      throw const AppFailure(AppFailureKind.timeout, '检查更新超时，请稍后重试');
    } on FormatException {
      throw const AppFailure(AppFailureKind.protocol, '更新信息格式异常');
    } on IOException {
      _checkCancellation(cancellation);
      throw const AppFailure(AppFailureKind.network, '检查更新失败，请检查网络连接');
    } finally {
      remove();
      client.close(force: true);
      _clients.remove(client);
    }
  }

  static AppRelease? parseReleases(
    String body, {
    bool includePrereleases = false,
    String metadataMirror = '',
    UpdateTarget? target,
  }) {
    try {
      if (utf8.encode(body).length > maxResponseBytes) {
        throw const FormatException();
      }
      final Object? decoded = jsonDecode(body);
      if (decoded is! List<Object?> || decoded.length > 100) {
        throw const FormatException();
      }
      AppRelease? newest;
      var missingPackage = false;
      AppVersion? invalidAsset;
      for (final item in decoded) {
        if (item is! Map<String, Object?> ||
            item['draft'] is! bool ||
            item['prerelease'] is! bool ||
            item['tag_name'] is! String) {
          throw const FormatException();
        }
        // GitHub release flags determine eligibility, not the tag spelling.
        if (item['draft'] == true ||
            !includePrereleases && item['prerelease'] == true) {
          continue;
        }
        final tag = item['tag_name'];
        if (tag is! String) throw const FormatException();
        final version = AppVersion.tryParse(tag);
        // Unrelated/non-version tags are not update candidates.
        if (version == null) continue;
        final urlText = item['html_url'];
        final url = urlText is String ? Uri.tryParse(urlText) : null;
        if (url == null ||
            url.scheme != 'https' ||
            url.host != 'github.com' ||
            url.port != 443 ||
            url.userInfo.isNotEmpty ||
            url.hasQuery ||
            url.hasFragment ||
            url.pathSegments.length != 5 ||
            url.pathSegments.take(4).join('/') !=
                'CKopoer/BiliSail/releases/tag' ||
            url.pathSegments.last != tag) {
          throw const FormatException();
        }
        final notes = item['body'];
        if (notes != null && notes is! String) throw const FormatException();
        final text = notes is String ? notes : '';
        var assets = const <UpdateAsset>[];
        if (target != null) {
          try {
            assets = _packages(item, tag, version, target);
          } on FormatException {
            if (invalidAsset == null || version.compareTo(invalidAsset) > 0) {
              invalidAsset = version;
            }
            continue;
          }
          if (assets.isEmpty) {
            missingPackage = true;
            continue;
          }
        }
        final release = AppRelease(
          metadataMirror: metadataMirror,
          assets: assets,
          version: version,
          prerelease: item['prerelease'] == true,
          url: url,
          notes: text.length > 12000
              ? '${text.substring(0, 12000)}\n…完整说明请查看 Release 页面'
              : text,
        );
        if (newest == null || version.compareTo(newest.version) > 0) {
          newest = release;
        }
      }
      if (invalidAsset != null &&
          (newest == null || invalidAsset.compareTo(newest.version) >= 0)) {
        throw const AppFailure(
          AppFailureKind.protocol,
          '安装包信息或校验值无效，请前往 GitHub 查看',
        );
      }
      if (newest == null && missingPackage) {
        throw const AppFailure(AppFailureKind.notFound, '暂无适用于当前安装方式的版本');
      }
      if (newest == null &&
          decoded.isNotEmpty &&
          decoded.any(
            (item) =>
                item is Map<String, Object?> &&
                item['draft'] == false &&
                (includePrereleases || item['prerelease'] == false),
          )) {
        throw const FormatException();
      }
      return newest;
    } on FormatException {
      throw const AppFailure(AppFailureKind.protocol, 'GitHub 更新信息格式异常');
    }
  }

  static List<UpdateAsset> _packages(
    Map<String, Object?> item,
    String tag,
    AppVersion version,
    UpdateTarget target,
  ) {
    final raw = item['assets'];
    final releaseId = item['id'];
    if (raw is! List<Object?> || releaseId is! int || releaseId <= 0) {
      throw const FormatException();
    }
    final result = <UpdateAsset>[];
    for (final format in target.formats) {
      final name =
          'BiliSail-${version.label}-${format.platform}-${target.arch}.${format.extension}';
      final matches = raw.whereType<Map<String, Object?>>().where(
        (a) => a['name'] == name,
      );
      if (matches.isEmpty) continue;
      if (matches.length != 1) throw const FormatException();
      final asset = matches.single;
      final id = asset['id'];
      final size = asset['size'];
      final hash = asset['digest'];
      final url =
          'https://github.com/CKopoer/BiliSail/releases/download/${Uri.encodeComponent(tag)}/${Uri.encodeComponent(name)}';
      if (id is! int ||
          id <= 0 ||
          size is! int ||
          size <= 0 ||
          size > 512 * 1024 * 1024 ||
          asset['state'] != 'uploaded' ||
          asset['browser_download_url'] != url ||
          hash is! String ||
          !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(hash)) {
        throw const FormatException();
      }
      result.add(
        UpdateAsset(
          id: id,
          releaseId: releaseId,
          name: name,
          url: Uri.parse(url),
          size: size,
          digest: hash.substring(7),
          format: format,
          target: target,
        ),
      );
    }
    return List.unmodifiable(result);
  }

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close(force: true);
    }
    _clients.clear();
  }
}
