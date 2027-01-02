import '../../../domain/app_client_kind.dart';

export '../../../domain/app_client_kind.dart';

enum AuthStatus {
  guest,
  restoring,
  creatingQr,
  waitingPasswordSms,
  authenticating,
  waitingScan,
  waitingConfirm,
  expired,
  signedIn,
  failed,
}

final class AuthState {
  const AuthState({
    this.status = AuthStatus.guest,
    this.userName,
    this.avatarUrl,
    this.mid,
    this.qrUri,
    this.message,
    this.appSessionAvailable = false,
    this.appClientKind,
    this.isVip = false,
  });
  final AuthStatus status;
  final String? userName;
  final Uri? avatarUrl;
  final String? mid;
  final Uri? qrUri;
  final String? message;
  final bool appSessionAvailable;
  final AppClientKind? appClientKind;
  final bool isVip;
  bool get isSignedIn => status == AuthStatus.signedIn;
  bool get isBusy => const {
    AuthStatus.restoring,
    AuthStatus.creatingQr,
    AuthStatus.authenticating,
  }.contains(status);
}

abstract interface class AuthRepository {
  AuthState get current;
  Stream<AuthState> get changes;
  Future<void> restore();
  Future<void> signIn();
  void cancelSignIn();
  Future<void> signOut();
}

/// A QR login provider that can issue credentials for a chosen App client.
abstract interface class AppLoginRepository implements AuthRepository {
  @override
  Future<void> signIn({AppClientKind clientKind = AppClientKind.androidPhone});

  /// Pause new polls during an external confirmation without extending the QR.
  void setQrPollingPaused(bool paused);
}
