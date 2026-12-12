import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models.dart';
import '../transport.dart';
import 'proto.dart';
import 'transport.dart';

/// Exactly one length-prefixed protobuf per call. The transport joins HTTP/2
/// DATA fragments and collects both initial and trailing headers first.
Uint8List grpcFrame(Uint8List payload) {
  if (payload.length > grpcMaxBytes) throw const FormatException();
  final bytes = Uint8List(5 + payload.length);
  ByteData.sublistView(bytes).setUint32(1, payload.length);
  bytes.setAll(5, payload);
  return bytes;
}

ProtoMessage grpcReply(ApiHttpResponse response, String endpoint) {
  String? field(String name) {
    final values = response.header(name);
    if (values.length > 1) throw const FormatException('Ambiguous header');
    return values.firstOrNull;
  }

  if (response.statusCode != 200) {
    throw ApiFailure(
      switch (response.statusCode) {
        401 => ApiFailureCategory.authentication,
        403 => ApiFailureCategory.permission,
        _ => ApiFailureCategory.http,
      },
      endpoint,
      httpStatus: response.statusCode,
    );
  }
  final type = field('content-type')?.split(';').first.trim().toLowerCase();
  if (type != 'application/grpc' && type != 'application/grpc+proto') {
    throw const FormatException('Unexpected gRPC content type');
  }
  final rawStatus = field('grpc-status') ?? '';
  final status = int.tryParse(rawStatus, radix: 10);
  if (status == null || status < 0 || status > 16 || '$status' != rawStatus) {
    throw const FormatException('Invalid gRPC status');
  }
  if (status != 0) {
    final code = _businessCode(field('grpc-status-details-bin'));
    throw grpcFailure(endpoint, code, status: status);
  }
  final data = response.body;
  if (data.length < 5 ||
      data.length > grpcMaxBytes + 5 ||
      ByteData.sublistView(data).getUint32(1) != data.length - 5) {
    throw const FormatException('Invalid unary message length');
  }
  final payload = Uint8List.sublistView(data, 5);
  if (data[0] == 0) return ProtoMessage.parse(payload);
  // Dart's inflater also accepts zlib streams. Require the gzip envelope
  // advertised by this stream, including the size in the little-endian footer.
  if (data[0] != 1 ||
      field('grpc-encoding') != 'gzip' ||
      payload.length < 18 ||
      payload[0] != 0x1f ||
      payload[1] != 0x8b) {
    throw const FormatException('Invalid gRPC compression');
  }
  final output = _LimitedBytes();
  final decoder = gzip.decoder.startChunkedConversion(output);
  // Check the budget as zlib emits chunks instead of allocating a decoded
  // message based on the sender's declared (or gzip trailer) length.
  for (var i = 0; i < payload.length; i += 4096) {
    decoder.add(
      Uint8List.sublistView(payload, i, (i + 4096).clamp(0, payload.length)),
    );
  }
  decoder.close();
  final size = ByteData.sublistView(
    payload,
  ).getUint32(payload.length - 4, Endian.little);
  if (size != output.bytes.length) {
    throw const FormatException('Invalid gRPC gzip length');
  }
  return ProtoMessage.parse(output.bytes.takeBytes());
}

ApiFailure grpcFailure(String endpoint, int? code, {int? status}) {
  final category = switch (code) {
    -352 || -401 || -412 || -509 || -799 => ApiFailureCategory.rateLimited,
    -101 || -111 || -2 || -3 => ApiFailureCategory.authentication,
    -403 => ApiFailureCategory.permission,
    _ => switch (status) {
      4 => ApiFailureCategory.timeout,
      7 => ApiFailureCategory.permission,
      8 => ApiFailureCategory.rateLimited,
      16 => ApiFailureCategory.authentication,
      _ => ApiFailureCategory.unavailable,
    },
  };
  return ApiFailure(
    category,
    endpoint,
    businessCode: code,
    requiresVerification: code == -401,
    retryAfter: category == ApiFailureCategory.rateLimited
        ? const Duration(seconds: 30)
        : null,
  );
}

final class _LimitedBytes implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    if (bytes.length + data.length > grpcMaxBytes) {
      throw const FormatException('Inflated message too large');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

/// Bilibili puts its business status inside Status.details[].Any.value.
/// Neither the server's free-form message nor the binary metadata is logged.
int? _businessCode(String? encoded) {
  if (encoded == null || encoded.length > 32768) return null;
  try {
    final status = ProtoMessage.parse(base64.decode(base64.normalize(encoded)));
    for (final any in status.messages(3)) {
      final detail = any.message(2);
      if (detail != null && detail.has(1)) {
        return detail.integer(1).toSigned(32);
      }
    }
    final outer = status.integer(1).toSigned(32);
    if (outer < 0) return outer;
  } on FormatException {
    // An invalid optional detail must not mask a non-zero transport status.
  }
  return null;
}
