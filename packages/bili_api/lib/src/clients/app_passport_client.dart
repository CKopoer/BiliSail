import '../api_client.dart';
import '../app_profile.dart';
import '../models.dart';
import '../models/app_recommendation_models.dart';

final class AppPassportClient {
  AppPassportClient(
    this.api, {
    this.profile = ApiAppProfile.phone,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;
  final BiliApiClient api;
  final ApiAppProfile profile;
  final DateTime Function() _clock;

  Future<Map<String, Object?>> _session(
    String path,
    String endpoint,
    String buvid,
    ApiRequestContext context, {
    String? currentToken,
    Map<String, String> fields = const {},
  }) async {
    final device = await api.appDeviceInfo(context: context);
    final model = profile.deviceName(device);
    return api.requestAppJson(
      path,
      {
        'platform': 'android',
        'mobi_app': profile.mobiApp,
        'build': profile.build,
        'buvid': buvid,
        'local_id': buvid,
        'channel': 'master',
        'c_locale': 'zh_CN',
        's_locale': 'zh_CN',
        if (currentToken != null) ...{
          'device': profile.deviceClass,
          'device_name': model,
          'device_platform': 'Android${device.osVersion}$model',
          'from_access_key': currentToken,
        },
        ...fields,
      },
      endpoint: endpoint,
      profile: profile,
      buvid: buvid,
      deviceInfo: device,
      context: context,
    );
  }

  /// Only the Passport server can request rotation of a specific grant.
  Future<bool> needsRefresh({
    required String mid,
    required String accessToken,
    required String buvid,
    required ApiRequestContext context,
  }) async {
    const endpoint = 'app_token_info';
    final info = await _session(
      '/x/passport-login/oauth2/info',
      endpoint,
      buvid,
      context,
      currentToken: accessToken,
      fields: {'access_key': accessToken},
    );
    if ('${info['mid']}' != mid ||
        (info['access_token'] != null && info['access_token'] != accessToken)) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return switch (info['refresh']) {
      true || 1 => true,
      false || 0 => false,
      _ => throw const ApiFailure(ApiFailureCategory.protocol, endpoint),
    };
  }

  Future<int> serverTimestamp({
    required String buvid,
    required ApiRequestContext context,
  }) async {
    const endpoint = 'app_token_timestamp';
    final data = await _session(
      '/x/passport-login/timestamp',
      endpoint,
      buvid,
      context,
    );
    final timestamp = data['timestamp'];
    if (timestamp is! int || timestamp <= 0) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return timestamp;
  }

  Future<({ApiAppCredentials credentials, List<ApiLoginCookie> cookies})>
  refresh({
    required String mid,
    required String accessToken,
    required String refreshToken,
    required String buvid,
    required int timestamp,
    required ApiRequestContext context,
  }) async {
    const endpoint = 'app_token_refresh';
    final data = await _session(
      '/x/passport-login/oauth2/refresh_token',
      endpoint,
      buvid,
      context,
      currentToken: accessToken,
      fields: {
        'access_key': accessToken,
        'refresh_token': refreshToken,
        'sts': '$timestamp',
      },
    );
    final grant = parseLogin(data, endpoint: endpoint);
    final next = grant.credentials;
    final usable = RegExp(r'^[!-~]{1,4096}$');
    if (data['status'] != null && data['status'] != 0 ||
        next == null ||
        next.mid != mid ||
        next.accessToken == accessToken ||
        !usable.hasMatch(next.accessToken) ||
        !usable.hasMatch(next.refreshToken ?? '') ||
        grant.cookies.isEmpty) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return (credentials: next, cookies: grant.cookies);
  }

  /// Confirm the old grant only after its replacement is durable. The
  /// session and from_access_key belong to the new, verified identity.
  Future<void> confirmRefresh({
    required String oldAccessToken,
    required String oldRefreshToken,
    required ApiAppCredentials current,
    required String session,
    required String buvid,
    required int timestamp,
    required ApiRequestContext context,
  }) async {
    await _session(
      '/x/passport-login/confirm/refresh',
      'app_token_confirm',
      buvid,
      context,
      currentToken: current.accessToken,
      fields: {
        'access_key': oldAccessToken,
        'refresh_token': oldRefreshToken,
        'mid': current.mid,
        'session': session,
        'revoke_api': 'REFRESH_CONFIRM_REVOKE',
        'sts': '$timestamp',
      },
    );
  }

  Map<String, String> get _qrParameters => {
    'local_id': '0',
    'platform': 'android',
    'mobi_app': profile.mobiApp,
  };

  Future<ApiAppQrCode> generate({
    required String buvid,
    ApiRequestContext? context,
  }) async {
    final data = await api.requestAppJson(
      '/x/passport-tv-login/qrcode/auth_code',
      _qrParameters,
      endpoint: 'app_qr_generate',
      profile: profile,
      buvid: buvid,
      context: context,
    );
    final code = data['auth_code'], rawUrl = data['url'];
    final url = rawUrl is String ? Uri.tryParse(rawUrl) : null;
    if (code is! String ||
        code.isEmpty ||
        code.length > 1024 ||
        url == null ||
        url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        !(url.host == 'bilibili.com' || url.host.endsWith('.bilibili.com'))) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'app_qr_generate');
    }
    return ApiAppQrCode(url: url, authCode: code);
  }

  Future<ApiAppQrPoll> poll({
    required String buvid,
    required String authCode,
    ApiRequestContext? context,
  }) async {
    final data = await api.requestAppJson(
      '/x/passport-tv-login/qrcode/poll',
      {
        if (profile == ApiAppProfile.phone)
          ..._qrParameters
        else
          'local_id': '0',
        'auth_code': authCode,
      },
      endpoint: 'app_qr_poll',
      profile: profile,
      buvid: buvid,
      context: context,
    );
    final status = data['status_code'];
    if (status != null) {
      return ApiAppQrPoll(switch (status) {
        86038 => ApiQrStatus.expired,
        86090 => ApiQrStatus.waitingConfirm,
        _ => ApiQrStatus.waitingScan,
      });
    }
    return parseLogin(data, endpoint: 'app_qr_poll');
  }

  /// Validates the shared token/Cookie response of App login endpoints.
  ApiAppQrPoll parseLogin(
    Map<String, Object?> data, {
    required String endpoint,
  }) {
    final token = data['token_info'] ?? data;
    if (token is! Map<String, Object?>) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final mid = '${token['mid'] ?? ''}',
        access = token['access_token'],
        seconds = token['expires_in'];
    if (!RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(mid) ||
        access is! String ||
        access.isEmpty ||
        access.length > 4096 ||
        seconds is! int ||
        seconds <= 0 ||
        seconds > 366 * 86400) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final refresh = token['refresh_token'];
    if (refresh != null &&
        (refresh is! String || refresh.isEmpty || refresh.length > 4096)) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final cookies = <ApiLoginCookie>[];
    final info = data['cookie_info'];
    if (info != null) {
      final entries = info is Map<String, Object?> ? info['cookies'] : null;
      if (entries is! List || entries.length > 128) {
        throw ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      for (final entry in entries) {
        if (entry is! Map<String, Object?>) {
          throw ApiFailure(ApiFailureCategory.protocol, endpoint);
        }
        final name = entry['name'], value = entry['value'];
        final domain = entry['domain'] ?? '.bilibili.com';
        final expiry = entry['expires'];
        final path = entry['path'] ?? '/';
        final secure = entry['secure'] ?? true;
        if (name is! String ||
            name.isEmpty ||
            name.length > 256 ||
            RegExp(r'[\x00-\x20;,=]').hasMatch(name) ||
            value is! String ||
            value.length > 8192 ||
            RegExp(r'[\r\n\x00;]').hasMatch(value) ||
            path is! String ||
            !path.startsWith('/') ||
            RegExp(r'[\r\n\x00;]').hasMatch(path) ||
            !const {true, false, 0, 1}.contains(secure) ||
            domain is! String ||
            !const {'bilibili.com', '.bilibili.com'}.contains(domain) ||
            (expiry != null &&
                (expiry is! int || expiry < 0 || expiry > 8640000000000))) {
          throw ApiFailure(ApiFailureCategory.protocol, endpoint);
        }
        cookies.add(
          ApiLoginCookie(
            name: name,
            value: value,
            domain: 'bilibili.com',
            path: path,
            secure: secure == true || secure == 1,
            expires: expiry is int && expiry > 0
                ? DateTime.fromMillisecondsSinceEpoch(
                    expiry * 1000,
                    isUtc: true,
                  )
                : null,
          ),
        );
      }
    }
    return ApiAppQrPoll(
      ApiQrStatus.confirmed,
      credentials: ApiAppCredentials(
        mid: mid,
        accessToken: access,
        expiresAt: _clock().add(Duration(seconds: seconds)),
        refreshToken: refresh as String?,
      ),
      cookies: List.unmodifiable(cookies),
    );
  }
}
