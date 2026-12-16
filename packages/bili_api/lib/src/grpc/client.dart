import 'dart:async';

import '../app_profile.dart';
import '../models.dart';
import '../risk_control.dart';
import 'codec.dart';
import 'identity.dart';
import 'proto.dart';
import 'transport.dart';

/// A missing credential is resolved before the request. Once a method has
/// been selected, all outcomes (including transport errors) are terminal.
final class GrpcClient {
  GrpcClient(
    this.identity,
    ApiGrpcTransport? transport,
    this.clock,
    this.risk, {
    this.onAuthenticationFailure,
  }) : _transport = transport ?? Http2GrpcTransport();
  final ApiGrpcIdentity? Function()? identity;
  final ApiGrpcTransport _transport;
  final DateTime Function() clock;
  final ApiRiskControl risk;
  final void Function(String accessToken)? onAuthenticationFailure;
  final _active = <ApiCancellation>{};
  bool _closed = false;

  static const _im = '/bilibili.im.interface.v1.ImInterface';
  static const _app = '/bilibili.app.im.v1.im';
  static const gateway = '/bilibili.im.gateway.interface.v1.ImGatewayApi';
  static const _methods = {
    '$gateway/MsgFeedMsgList',
    '$gateway/ClearBubbleMsg',
    '$_im/GetTotalUnread',
    '$_app/GetQuickLinkUnread',
    '$_im/SyncFetchSessionMsgs',
    '$_im/SendMsg',
    '$_app/SessionMain',
    '$_app/SessionSecondary',
    '$_app/PinSession',
    '$_app/UnpinSession',
    '$_app/ClearUnread',
    '$_app/KeywordBlockingList',
    '$_app/KeywordBlockingAdd',
    '$_app/KeywordBlockingDelete',
  };

  bool get available => identity?.call()?.usableAt(clock()) == true;

  void close() {
    _closed = true;
    for (final call in _active.toList()) {
      call.cancel();
    }
    if (_transport case final Http2GrpcTransport transport) transport.close();
  }

  Future<ProtoMessage?> request(
    String path,
    String endpoint,
    ProtoWriter request, {
    required ApiRequestContext context,
    required void Function() checkContext,
    required Future<AppDeviceInfo> Function() device,
    required String sessionId,
    required String traceId,
    String? expectedMid,
  }) async {
    if (!_methods.contains(path)) throw ArgumentError('Unregistered RPC');
    checkContext();
    final account = identity?.call();
    if (account == null || !account.usableAt(clock())) return null;
    if (expectedMid != null && expectedMid != account.mid) {
      throw ApiFailure(ApiFailureCategory.authentication, endpoint);
    }
    final uri = Uri.https(grpcHost, path);
    final epoch = context.sessionEpoch;
    final deadline = context.deadline!;
    final signal = ApiCancellation();
    final detach = context.cancellation?.onCancel(signal.cancel);
    _active.add(signal);
    void check() {
      checkContext();
      final current = identity?.call();
      if (_closed ||
          signal.isCancelled ||
          current == null ||
          current.mid != account.mid ||
          current.buvid != account.buvid ||
          current.accessToken != account.accessToken ||
          !current.usableAt(clock())) {
        throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
      }
    }

    Future<ProtoMessage> send() async {
      check();
      risk.check(uri, endpoint, epoch, clock());
      final profile = await device();
      check();
      risk.check(uri, endpoint, epoch, clock());
      final remaining = deadline.difference(clock());
      final response = await _transport.postGrpc(
        uri,
        bytes: grpcFrame(request.takeBytes()),
        headers: grpcHeaders(
          account,
          profile,
          traceId: traceId,
          sessionId: sessionId,
          remaining: remaining,
        ),
        timeout: remaining,
        cancellation: signal,
      );
      check();
      risk.inspect(uri, endpoint, response, epoch, clock());
      try {
        final reply = grpcReply(response, endpoint);
        // PinSessionReply can carry a business rejection in a successful RPC.
        if (path == '$_app/PinSession' && reply.integer(2) != 0) {
          throw grpcFailure(endpoint, reply.integer(2));
        }
        check();
        return reply;
      } on ApiFailure catch (failure) {
        if (failure.category == ApiFailureCategory.rateLimited) {
          risk.record(uri, epoch, clock(), failure);
        }
        rethrow;
      }
    }

    try {
      return await Future.any([
        send(),
        signal.whenCancelled.then<ProtoMessage>(
          (_) => throw ApiFailure(ApiFailureCategory.cancelled, endpoint),
        ),
      ]).timeout(deadline.difference(clock()));
    } on TimeoutException {
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    } on ApiFailure catch (failure) {
      check();
      if (failure.category == ApiFailureCategory.authentication) {
        onAuthenticationFailure?.call(account.accessToken);
      }
      rethrow;
    } on FormatException {
      check();
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    } on Exception {
      check();
      throw ApiFailure(ApiFailureCategory.network, endpoint);
    } finally {
      detach?.call();
      _active.remove(signal);
      signal.cancel();
    }
  }
}
