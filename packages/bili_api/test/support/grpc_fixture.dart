import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/codec.dart';
import 'package:bili_api/src/grpc/proto.dart';

final class GrpcFixture implements ApiGrpcTransport, ApiTransport {
  GrpcFixture(this.respond);
  final ProtoWriter Function(String path, ProtoMessage body) respond;
  final paths = <String>[];
  late final api = BiliApiClient(
    transport: this,
    grpcTransport: this,
    grpcIdentity: () => ApiGrpcIdentity(
      mid: '42',
      accessToken: 'test',
      buvid: 'XY1234567890123456',
      expiresAt: DateTime(2099),
    ),
  );

  @override
  Future<ApiHttpResponse> postGrpc(
    Uri uri, {
    required Uint8List bytes,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    paths.add(uri.path);
    final reply = respond(
      uri.path,
      ProtoMessage.parse(Uint8List.sublistView(bytes, 5)),
    );
    return ApiHttpResponse(200, grpcFrame(reply.takeBytes()), const {
      'content-type': ['application/grpc'],
      'grpc-status': ['0'],
    });
  }

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) => throw StateError('Unexpected Web request');
}
