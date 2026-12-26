import '../../../domain/app_client_kind.dart';

/// Internal data-port credentials; UI consumes AuthState summaries instead.
final class AppSessionCredentials {
  const AppSessionCredentials({
    required this.mid,
    required this.accessToken,
    required this.expiresAt,
    required this.buvid,
    this.clientKind,
    this.refreshToken,
    this.invalid = false,
  });
  final String mid, accessToken, buvid;

  /// Null for credentials saved before the login client was recorded.
  final AppClientKind? clientKind;
  final String? refreshToken;
  final DateTime expiresAt;
  final bool invalid;
}

abstract interface class AppSessionCredentialsPort {
  AppSessionCredentials? get appCredentials;
  Future<void> invalidateAppCredentials(AppSessionCredentials expected);
}
