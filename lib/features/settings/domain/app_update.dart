import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/update_package.dart';

export '../../../domain/update_package.dart';

final class AppUpdateLinks {
  static final repository = Uri.https('github.com', '/CKopoer/BiliSail');
  static final releases = Uri.https('github.com', '/CKopoer/BiliSail/releases');
  static final releaseApi = Uri.https(
    'api.github.com',
    '/repos/CKopoer/BiliSail/releases',
    {'per_page': '100'},
  );

  static Uri viaMirror(Uri original, String source) {
    final prefix = normalizeUpdateMirror(source);
    if (prefix == null) {
      throw const AppFailure(AppFailureKind.protocol, '更新镜像地址无效');
    }
    return prefix.isEmpty ? original : Uri.parse('$prefix$original');
  }
}

/// Semantic version precedence, then the numeric Flutter build revision.
final class AppVersion implements Comparable<AppVersion> {
  AppVersion._(
    this.label,
    this.major,
    this.minor,
    this.patch,
    this.build,
    List<String> prerelease,
  ) : prerelease = List.unmodifiable(prerelease);

  final String label;
  final int major, minor, patch, build;
  final List<String> prerelease;

  static AppVersion? tryParse(String value) {
    if (value.length > 128) return null;
    final match = RegExp(
      r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$',
    ).firstMatch(value);
    if (match == null) return null;
    final core = [
      for (var i = 1; i <= 3; i++) int.tryParse(match.group(i) ?? ''),
    ];
    if (core.any((part) => part == null)) return null;
    final prerelease = match.group(4)?.split('.') ?? <String>[];
    for (final part in prerelease) {
      if (RegExp(r'^\d+$').hasMatch(part) &&
          (part.length > 1 && part.startsWith('0') ||
              int.tryParse(part) == null)) {
        return null;
      }
    }
    final metadata = match.group(5);
    final numericBuild =
        metadata != null && RegExp(r'^\d+$').hasMatch(metadata);
    final build = numericBuild ? int.tryParse(metadata) : 0;
    if (build == null) return null;
    return AppVersion._(
      value.startsWith('v') ? value.substring(1) : value,
      core[0] ?? 0,
      core[1] ?? 0,
      core[2] ?? 0,
      build,
      prerelease,
    );
  }

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      final result = a.compareTo(b);
      if (result != 0) return result;
    }
    if (prerelease.isEmpty != other.prerelease.isEmpty) {
      return prerelease.isEmpty ? 1 : -1;
    }
    for (var i = 0; i < prerelease.length && i < other.prerelease.length; i++) {
      final a = prerelease[i], b = other.prerelease[i];
      final aNumber = int.tryParse(a), bNumber = int.tryParse(b);
      final result = aNumber != null && bNumber != null
          ? aNumber.compareTo(bNumber)
          : aNumber != null
          ? -1
          : bNumber != null
          ? 1
          : a.compareTo(b);
      if (result != 0) return result;
    }
    final length = prerelease.length.compareTo(other.prerelease.length);
    return length != 0 ? length : build.compareTo(other.build);
  }
}

final class AppRelease {
  const AppRelease({
    required this.version,
    required this.url,
    this.notes = '',
    this.prerelease = false,
    this.metadataMirror = '',
    this.assets = const [],
  });
  final AppVersion version;
  final Uri url;
  final String notes;
  final bool prerelease;
  final String metadataMirror;
  final List<UpdateAsset> assets;
}

const updateMirrors = ['https://gh-proxy.com/', 'https://gh-proxy.org/'];

/// Empty selects GitHub. Only HTTPS prefix proxies are supported.
String? normalizeUpdateMirror(Object? value) {
  if (value is! String) return null;
  final input = value.trim();
  if (input.isEmpty) return '';
  if (input.length > 512 || RegExp(r'[\s\\?#@]').hasMatch(input)) return null;
  final uri = Uri.tryParse(input);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !RegExp(r'^(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,}$').hasMatch(uri.host) ||
      uri.host.endsWith('.localhost') ||
      uri.host.endsWith('.local') ||
      !RegExp(r'^[/a-zA-Z0-9._~-]*$').hasMatch(uri.path)) {
    return null;
  }
  return '${uri.toString().replaceFirst(RegExp(r'/+$'), '')}/';
}

abstract interface class UpdateFiles {
  Future<String> download(
    UpdateAsset asset,
    String mirror,
    RequestCancellation cancellation,
    void Function(int bytes) onProgress,
  );
  Future<String?> open(UpdateAsset asset, String path, {required bool save});
}

abstract interface class AppUpdateRepository {
  Future<AppVersion> installedVersion();
  Future<AppRelease?> latestRelease(
    RequestCancellation cancellation, {
    bool includePrereleases = false,
    String mirror = '',
  });
}

abstract interface class UpdateCheckStore {
  Future<bool> hasSuccessfulCheck(String day);

  /// Only the first successful startup check for the local day may prompt.
  Future<bool> claimSuccessfulDay(String day, RequestCancellation cancellation);

  Future<bool> isSkipped(AppVersion version);
  Future<void> skipVersion(AppVersion version);
}
