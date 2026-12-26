import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/codec.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:bili_api/src/grpc/transport.dart';
import 'package:http2/http2.dart';
import 'package:test/test.dart';

import 'message_client_test.dart' show Transport, cookies;

const _session = '/bilibili.app.im.v1.im/SessionMain';
const _headers = {
  'content-type': ['application/grpc'],
  'grpc-status': ['0'],
};

ApiGrpcIdentity _identity([String mid = '42']) => ApiGrpcIdentity(
  mid: mid,
  buvid: 'XY1234567890123456',
  accessToken: 'app-fixture',
  expiresAt: DateTime.utc(2099),
);

ApiHttpResponse _ok([ProtoWriter? reply]) => ApiHttpResponse(
  200,
  grpcFrame((reply ?? ProtoWriter()).takeBytes()),
  _headers,
);

Matcher _failure(ApiFailureCategory category) =>
    throwsA(isA<ApiFailure>().having((e) => e.category, 'category', category));

class _Epoch implements ApiSessionProvider {
  @override
  int sessionEpoch = 4;
}

class _Transport implements ApiGrpcTransport {
  FutureOr<ApiHttpResponse> Function() respond = _ok;
  final started = Completer<ApiCancellation>();
  int calls = 0;
  late Map<String, String> lastHeaders;
  @override
  Future<ApiHttpResponse> postGrpc(
    Uri uri, {
    required Uint8List bytes,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    calls++;
    lastHeaders = headers;
    if (!started.isCompleted) started.complete(cancellation!);
    return respond();
  }
}

void main() {
  group('Protobuf and gRPC message boundaries', () {
    test('preserves int64, UTF-8 and skips unknown fixed-width fields', () {
      final encoded =
          (ProtoWriter()
                ..integer(1, -101)
                ..integer(2, 9223372036854775807)
                ..string(3, '私信'))
              .takeBytes();
      final message = ProtoMessage.parse([
        33,
        ...List.filled(8, 0),
        45,
        1,
        2,
        3,
        4,
        ...encoded,
      ]);
      expect(message.integer(1), -101);
      expect(message.integer(2), 9223372036854775807);
      expect(message.string(3), '私信');
      expect(() => message.string(4), throwsFormatException);
      expect(() => message.integer(3), throwsFormatException);
      for (final bad in <List<int>>[
        [0],
        [8, 128],
        [8, ...List.filled(9, 255), 2],
        [10, 10, 1],
        [13, 0],
        [11],
      ]) {
        expect(() => ProtoMessage.parse(bad), throwsFormatException);
      }
    });

    test('requires exactly one complete frame and an unambiguous status', () {
      for (final data in <List<int>>[
        [],
        [0, 0, 0, 0],
        [2, 0, 0, 0, 0],
        [0, 0, 0, 1, 0],
        [0, 0, 0, 0, 0, 1],
        [1, 0, 0, 0, 0],
        [...Uint8List(10)],
      ]) {
        expect(
          () => grpcReply(
            ApiHttpResponse(200, Uint8List.fromList(data), _headers),
            'test',
          ),
          throwsFormatException,
        );
      }
      for (final fields in [
        <String, List<String>>{},
        {..._headers, 'grpc-status': <String>[]},
        {
          ..._headers,
          'grpc-status': ['0', '0'],
        },
        {
          ..._headers,
          'grpc-status': ['+0'],
        },
        {
          ..._headers,
          'content-type': ['text/html'],
        },
      ]) {
        expect(
          () => grpcReply(ApiHttpResponse(200, Uint8List(5), fields), 'test'),
          throwsFormatException,
        );
      }
    });

    test('limits inflation and rejects corrupt compressed payloads', () {
      ProtoMessage decode(List<int> compressed) => grpcReply(
        ApiHttpResponse(
          200,
          grpcFrame(Uint8List.fromList(compressed))..[0] = 1,
          {
            ..._headers,
            'grpc-encoding': ['gzip'],
          },
        ),
        'test',
      );
      expect(() => decode([1, 2, 3]), throwsFormatException);
      expect(
        () => decode(gzip.encode(Uint8List(grpcMaxBytes + 1))),
        throwsFormatException,
      );
      final payload = (ProtoWriter()..string(1, 'A' * 900)).takeBytes();
      expect(decode(gzip.encode(payload)).string(1), 'A' * 900);
      expect(() => decode(zlib.encode(payload)), throwsFormatException);
      final bytes = gzip.encode(payload);
      expect(
        () => decode(bytes.sublist(0, bytes.length - 1)),
        throwsFormatException,
      );
    });
  });

  test(
    'HTTP/2 exchanges real fragmented DATA and trailers on one connection',
    () async {
      final up = StreamController<List<int>>();
      final down = StreamController<List<int>>();
      final server = ServerTransportConnection.viaStreams(up.stream, down.sink);
      var connections = 0;
      final transport = Http2GrpcTransport(
        connect: () async {
          connections++;
          return ClientTransportConnection.viaStreams(down.stream, up.sink);
        },
      );
      final api = BiliApiClient(
        grpcIdentity: _identity,
        grpcTransport: transport,
        cookieJar: cookies(),
      );
      addTearDown(() async {
        api.close();
        await server.terminate();
      });
      final messages = MessageClient(api);
      final received = <String>[];
      final serverDone = server.incomingStreams.take(2).asyncMap((
        stream,
      ) async {
        final headers = <String, String>{};
        final request = BytesBuilder();
        await for (final event in stream.incomingMessages) {
          if (event is HeadersStreamMessage) {
            for (final header in event.headers) {
              headers[ascii.decode(header.name)] = ascii.decode(header.value);
            }
          } else if (event is DataStreamMessage) {
            request.add(event.bytes);
          }
        }
        final path = headers[':path']!;
        received.add(path);
        expect(headers[':method'], 'POST');
        expect(headers[':authority'], 'app.bilibili.com');
        expect(headers['te'], 'trailers');
        expect(headers['authorization'], 'identify_v1 app-fixture');
        expect(headers['x-bili-mid'], '42');
        expect(headers.containsKey('cookie'), isFalse);
        final metadata = ProtoMessage.parse(
          base64Decode(headers['x-bili-metadata-bin']!),
        );
        expect(metadata.string(1), 'app-fixture');
        expect(metadata.string(6), headers['buvid']);
        expect(metadata.string(2), 'android');
        final bytes = request.takeBytes();
        expect(bytes[0], 0);
        expect(ByteData.sublistView(bytes).getUint32(1), bytes.length - 5);
        if (path.endsWith('/SendMsg')) expect(bytes.length, greaterThan(260));
        final payload = (ProtoWriter()..string(30, 'unrecognized' * 88))
            .takeBytes();
        final framed = grpcFrame(Uint8List.fromList(gzip.encode(payload)))
          ..[0] = 1;
        stream.sendHeaders([
          Header.ascii(':status', '200'),
          Header.ascii('content-type', 'application/grpc+proto'),
          Header.ascii('grpc-encoding', 'gzip'),
        ]);
        stream.sendData(framed.sublist(0, 2));
        stream.sendData(framed.sublist(2, 6));
        stream.sendData(framed.sublist(6));
        stream.sendHeaders([Header.ascii('grpc-status', '0')], endStream: true);
      }).drain<void>();
      await Future.wait([
        messages.sessions(),
        messages.sendText('42', '43', '测试' * 180),
      ]);
      await serverDone;
      expect(connections, 1);
      expect(
        received,
        unorderedEquals([
          _session,
          '/bilibili.im.interface.v1.ImInterface/SendMsg',
        ]),
      );
    },
  );

  group('Session and request isolation', () {
    late _Epoch epoch;
    late _Transport transport;
    late Transport web;
    late BiliApiClient api;
    late MessageClient messages;
    late ApiGrpcIdentity? identity;
    final rejected = <String>[];
    setUp(() {
      rejected.clear();
      epoch = _Epoch();
      transport = _Transport();
      identity = _identity();
      web = Transport();
      api = BiliApiClient(
        grpcIdentity: () => identity,
        onGrpcAuthenticationFailure: rejected.add,
        grpcTransport: transport,
        transport: web,
        sessionProvider: epoch,
      );
      messages = MessageClient(api);
    });
    tearDown(() {
      api.close();
      expect(web.gets + web.posts, 0);
    });

    test(
      'HD session selects HD metadata, device and Fawkes together',
      () async {
        identity = ApiGrpcIdentity(
          mid: '42',
          buvid: 'XY1234567890123456',
          accessToken: 'app-fixture',
          expiresAt: DateTime.utc(2099),
          profile: ApiAppProfile.hd,
        );
        await messages.sessions();
        final headers = transport.lastHeaders;
        ProtoMessage binary(String key) =>
            ProtoMessage.parse(base64Decode(headers[key]!));
        final metadata = binary('x-bili-metadata-bin');
        final device = binary('x-bili-device-bin');
        expect(metadata.string(2), 'android_hd');
        expect(metadata.integer(4), 2001100);
        expect(device.integer(1), 5);
        expect(device.integer(2), 2001100);
        expect(device.string(4), 'android_hd');
        expect(device.string(13), '2.0.1');
        expect(binary('x-bili-fawkes-req-bin').string(1), 'android_hd');
        expect(
          headers['user-agent'],
          contains('mobi_app/android_hd build/2001100'),
        );
        expect(headers['authorization'], 'identify_v1 app-fixture');
      },
    );

    test(
      'decodes Bilibili status inside Any and cools down only that epoch',
      () async {
        final detail = ProtoWriter()
          ..integer(1, -352)
          ..string(2, 'sensitive');
        final status = ProtoWriter()
          ..integer(1, 2)
          ..message(3, ProtoWriter()..message(2, detail));
        transport.respond = () => ApiHttpResponse(200, Uint8List(0), {
          ..._headers,
          'grpc-status': ['2'],
          'grpc-status-details-bin': [
            base64Encode(status.takeBytes()).replaceAll('=', ''),
          ],
        });
        for (var i = 0; i < 2; i++) {
          await expectLater(
            messages.sessions(),
            throwsA(
              isA<ApiFailure>()
                  .having(
                    (e) => e.category,
                    'category',
                    ApiFailureCategory.rateLimited,
                  )
                  .having((e) => e.businessCode, 'code', -352)
                  .having(
                    (e) => e.toString(),
                    'redacted',
                    isNot(contains('sensitive')),
                  ),
            ),
          );
        }
        expect(transport.calls, 1);
        epoch.sessionEpoch++;
        transport.respond = _ok;
        expect((await messages.sessions()).items, isEmpty);
        expect(transport.calls, 2);
      },
    );

    test(
      'HTTP challenge and trailers-only authentication errors are terminal',
      () async {
        transport.respond = () => ApiHttpResponse(429, Uint8List(0), const {
          'retry-after': ['120'],
        });
        await expectLater(
          messages.sessions(),
          _failure(ApiFailureCategory.rateLimited),
        );
        await expectLater(
          messages.sessions(),
          _failure(ApiFailureCategory.rateLimited),
        );
        transport.respond = () => ApiHttpResponse(200, Uint8List(0), {
          ..._headers,
          'grpc-status': ['16'],
        });
        await expectLater(
          messages.thread('43', 1),
          _failure(ApiFailureCategory.authentication),
        );
        expect(rejected, ['app-fixture']);
        expect(transport.calls, 2);
      },
    );

    test(
      'rejects unregistered methods, expired deadlines and stale epochs',
      () async {
        await expectLater(
          api.requestGrpc('/unexpected', 'test', ProtoWriter()),
          throwsArgumentError,
        );
        await expectLater(
          messages.sessions(
            context: ApiRequestContext(deadline: DateTime(2000)),
          ),
          _failure(ApiFailureCategory.timeout),
        );
        await expectLater(
          messages.sessions(context: const ApiRequestContext(sessionEpoch: 3)),
          _failure(ApiFailureCategory.cancelled),
        );
        expect(transport.calls, 0);
      },
    );

    test(
      'a changed identity blocks sending after waiting for device metadata',
      () async {
        final pending = Completer<AppDeviceInfo>();
        final scoped = BiliApiClient(
          grpcIdentity: () => identity,
          grpcTransport: transport,
          transport: web,
          loadAppDevice: () => pending.future,
        );
        addTearDown(scoped.close);
        final sending = MessageClient(scoped).sendText('42', '43', 'fixture');
        identity = _identity('100');
        pending.complete(const AppDeviceInfo());
        await expectLater(sending, _failure(ApiFailureCategory.cancelled));
        expect(transport.calls, 0);
      },
    );

    test('late results cannot cool down a different account', () async {
      final pending = Completer<ApiHttpResponse>();
      transport.respond = () => pending.future;
      final page = messages.sessions();
      await transport.started.future;
      epoch.sessionEpoch++;
      pending.complete(ApiHttpResponse(412, Uint8List(0), const {}));
      await expectLater(page, _failure(ApiFailureCategory.cancelled));
      transport.respond = _ok;
      await messages.sessions();
      expect(transport.calls, 2);
    });

    for (final action in ['cancel', 'close', 'timeout']) {
      test(
        '$action interrupts an unresponsive exchange without replay',
        () async {
          final pending = Completer<ApiHttpResponse>();
          transport.respond = () => pending.future;
          final signal = ApiCancellation();
          final page = messages.sessions(
            context: ApiRequestContext(
              cancellation: signal,
              deadline: action == 'timeout'
                  ? DateTime.now().add(const Duration(milliseconds: 100))
                  : null,
            ),
          );
          final cancellation = await transport.started.future;
          if (action == 'close') api.close();
          if (action == 'cancel') signal.cancel();
          await expectLater(
            page,
            _failure(
              action == 'timeout'
                  ? ApiFailureCategory.timeout
                  : ApiFailureCategory.cancelled,
            ),
          );
          expect(cancellation.isCancelled, isTrue);
          pending.complete(_ok());
          expect(transport.calls, 1);
        },
      );
    }
  });
}
