import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http2/http2.dart';

import '../models.dart';
import '../transport.dart';

const grpcHost = 'app.bilibili.com';
const grpcMaxBytes = 4 * 1024 * 1024;

/// One unary exchange, with the final HTTP/2 trailers in the response headers.
/// Implementations must not follow redirects or replay a stream.
abstract interface class ApiGrpcTransport {
  Future<ApiHttpResponse> postGrpc(
    Uri uri, {
    required Uint8List bytes,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  });
}

/// The socket has no ambient cookies or per-account defaults. Metadata belongs
/// to a single stream and the connection is discarded after a short idle time.
final class Http2GrpcTransport implements ApiGrpcTransport {
  Http2GrpcTransport({Future<ClientTransportConnection> Function()? connect})
    : _connect = connect ?? _open;

  final Future<ClientTransportConnection> Function() _connect;
  ClientTransportConnection? _connection;
  Future<ClientTransportConnection>? _opening;
  Timer? _idle;
  bool _closed = false;

  static Future<ClientTransportConnection> _open() async {
    final socket = await SecureSocket.connect(
      grpcHost,
      443,
      supportedProtocols: const ['h2'],
      timeout: const Duration(seconds: 10),
    );
    if (socket.selectedProtocol != 'h2') {
      socket.destroy();
      throw const FormatException('HTTP/2 negotiation failed');
    }
    return ClientTransportConnection.viaSocket(socket);
  }

  Future<ClientTransportConnection> _acquire() async {
    if (_closed) throw const ApiFailure(ApiFailureCategory.cancelled, 'grpc');
    final current = _connection;
    if (current != null && current.isOpen) return current;
    return _opening ??= _connect()
        .then((connection) {
          if (_closed) {
            unawaited(connection.terminate());
            throw const ApiFailure(ApiFailureCategory.cancelled, 'grpc');
          }
          _connection = connection;
          void activeChanged(bool active) {
            if (!identical(connection, _connection)) return;
            _idle?.cancel();
            if (!active) {
              _idle = Timer(const Duration(seconds: 30), () {
                _connection = null;
                unawaited(connection.finish());
              });
            }
          }

          connection.onActiveStateChanged = activeChanged;
          activeChanged(false);
          return connection;
        })
        .whenComplete(() => _opening = null);
  }

  void close() {
    _closed = true;
    _idle?.cancel();
    final connection = _connection;
    _connection = null;
    if (connection != null) unawaited(connection.terminate());
  }

  @override
  Future<ApiHttpResponse> postGrpc(
    Uri uri, {
    required Uint8List bytes,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    if (uri.origin != 'https://$grpcHost' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery) {
      throw ArgumentError('Invalid gRPC origin');
    }
    final connection = await _acquire();
    if (_closed || cancellation?.isCancelled == true) {
      throw const ApiFailure(ApiFailureCategory.cancelled, 'grpc');
    }
    final stream = connection.makeRequest([
      Header.ascii(':method', 'POST'),
      Header.ascii(':scheme', 'https'),
      Header.ascii(':authority', grpcHost),
      Header.ascii(':path', uri.path),
      for (final entry in headers.entries)
        Header(
          ascii.encode(entry.key),
          ascii.encode(entry.value),
          neverIndexed: true,
        ),
    ]);
    final detach = cancellation?.onCancel(stream.terminate);
    final fields = <String, List<String>>{};
    final body = BytesBuilder(copy: false);
    try {
      stream.sendData(bytes, endStream: true);
      await for (final message in stream.incomingMessages) {
        if (message is HeadersStreamMessage) {
          for (final header in message.headers) {
            final name = ascii.decode(header.name);
            if (const {
              ':status',
              'grpc-status',
              'grpc-status-details-bin',
              'grpc-encoding',
              'content-type',
              'retry-after',
            }.contains(name)) {
              (fields[name] ??= []).add(ascii.decode(header.value));
            }
          }
        } else if (message is DataStreamMessage) {
          if (body.length + message.bytes.length > grpcMaxBytes + 5) {
            stream.terminate();
            throw const FormatException('gRPC response too large');
          }
          body.add(message.bytes);
        }
      }
      final status = fields.remove(':status');
      if (status == null || status.length != 1) {
        throw const FormatException('Missing HTTP status');
      }
      return ApiHttpResponse(
        int.parse(status.single),
        body.takeBytes(),
        fields,
      );
    } finally {
      detach?.call();
    }
  }
}
