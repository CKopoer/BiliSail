import '../domain/auth_repository.dart';

extension AppClientLabel on AppClientKind {
  String get label => switch (this) {
    AppClientKind.androidPhone => 'Android 手机',
    AppClientKind.androidHd => 'Android 平板',
  };
}

extension AccountClientLabel on AuthState {
  String get clientLabel =>
      appClientKind?.label ?? (appSessionAvailable ? '旧版 App 登录' : '仅 Web');
}
