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
    this.isVip = false,
  });
  final AuthStatus status;
  final String? userName;
  final Uri? avatarUrl;
  final String? mid;
  final Uri? qrUri;
  final String? message;
  final bool appSessionAvailable;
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
