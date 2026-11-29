enum AppFailureKind {
  network,
  timeout,
  cancelled,
  authentication,
  permission,
  rateLimited,
  notFound,
  protocol,
  storage,
  playback,
  unknown,
}

final class AppFailure implements Exception {
  const AppFailure(
    this.kind,
    this.message, {
    this.requiresVerification = false,
  });

  final AppFailureKind kind;
  final String message;
  final bool requiresVerification;

  @override
  String toString() => message;
}
