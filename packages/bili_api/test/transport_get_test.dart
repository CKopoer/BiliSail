import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:dio/dio.dart';
import 'package:test/test.dart';

void main() {
  const limit = 4 * 1024 * 1024;
  const timeout = Duration(seconds: 5);
  late HttpServer server;
  late DioApiTransport transport;
  late Uri uri;
  late Completer<void> receivedHeaders;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    uri = Uri.http('127.0.0.1:${server.port}', '/fixture');
    receivedHeaders = Completer<void>();
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          if (!receivedHeaders.isCompleted) receivedHeaders.complete();
          handler.next(response);
        },
      ),
    );
    transport = DioApiTransport(dio: dio);
  });

  tearDown(() async {
    transport.close();
    await server.close(force: true);
  });

  test(
    'GET accepts exactly 4 MiB, preserves status and repeated headers',
    () async {
      server.listen((request) async {
        expect(request.headers.value('x-request'), 'fixture');
        final response = request.response;
        response.statusCode = HttpStatus.partialContent;
        response.headers.add('Set-Cookie', 'one=a');
        response.headers.add('Set-Cookie', 'two=b');
        response.contentLength = limit;
        response.add([1]);
        response.add(Uint8List(limit - 2));
        response.add([2]);
        await response.close();
      });
      final response = await transport.get(
        uri,
        headers: const {'X-Request': 'fixture'},
        timeout: timeout,
      );
      expect(response.statusCode, HttpStatus.partialContent);
      expect(response.body.length, limit);
      expect(response.body.first, 1);
      expect(response.body.last, 2);
      expect(response.header('SET-COOKIE'), ['one=a', 'two=b']);
    },
  );

  test('GET rejects a streamed byte over 4 MiB before EOF', () async {
    server.listen((request) {
      final response = request.response;
      response.bufferOutput = false;
      response.add(Uint8List(limit));
      response.add([1]);
      // Deliberately leave the chunked response open. Buffering until EOF
      // would yield a timeout instead of the size classification.
    });
    await expectLater(
      transport.get(uri, headers: const {}, timeout: timeout),
      _failsWith(ApiFailureCategory.protocol),
    );
  });

  test('GET cancellation after headers cannot return a partial body', () async {
    final cancellation = ApiCancellation();
    server.listen((request) {
      request.response
        ..bufferOutput = false
        ..contentLength = 100
        ..add([1, 2]);
    });
    final result = expectLater(
      transport.get(
        uri,
        headers: const {},
        timeout: timeout,
        cancellation: cancellation,
      ),
      _failsWith(ApiFailureCategory.cancelled),
    );
    await receivedHeaders.future.timeout(timeout);
    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    await result;
  });
}

Matcher _failsWith(ApiFailureCategory category) => throwsA(
  isA<ApiFailure>()
      .having((e) => e.category, 'category', category)
      .having((e) => e.endpointId, 'endpoint', 'transport'),
);
