import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

void main() {
  test('field offsets stay within each element and the supplied byte view', () {
    final text = utf8.encode('弹幕🚀');
    List<int> field(int number, List<int> bytes) => [
      (number << 3) | 2,
      bytes.length,
      ...bytes,
    ];
    final data = Uint8List.fromList([
      255,
      ...field(1, [
        ...field(12, '007'.codeUnits),
        ...field(6, [255, 254]), // Unknown metadata need not be valid UTF-8.
        ...field(7, text),
        ..._varint(26 << 3), 42,
      ]),
      ...field(1, [
        ...field(12, '1'.codeUnits),
        8, 1,
        ...field(7, 'A'.codeUnits),
        ...field(7, 'B'.codeUnits), // Last text wins.
        ..._varint(26 << 3), 43,
      ]),
      255,
    ]);
    final items = decodeDanmakuSegment(
      Uint8List.sublistView(data, 1, data.length - 1),
    );
    expect(items.map((item) => (item.id, item.content, item.interactionCid)), [
      ('007', '弹幕🚀', 42),
      ('1', 'B', 43),
    ]);
  });

  test('a truncated field cannot consume bytes from the next element', () {
    for (final field in [
      [58, 2, 65], // UTF-8
      [98, 2, 49], // string ID
      [50, 2, 1], // ignored metadata
      [8, 128], // varint
      [13, 1, 2, 3], // fixed32
      [9, 1, 2, 3, 4, 5, 6, 7], // fixed64
    ]) {
      final bytes = Uint8List.fromList([
        10,
        field.length,
        ...field,
        10,
        3,
        58,
        1,
        65,
      ]);
      expect(() => decodeDanmakuSegment(bytes), throwsA(isA<ApiFailure>()));
    }
  });

  test('only matching ordinary IDs retain their source CID', () {
    ApiDanmakuItem item(List<int> fields) {
      final bytes = [58, 1, 65, ..._varint(26 << 3), 42, ...fields];
      return decodeDanmakuSegment(
        Uint8List.fromList([10, bytes.length, ...bytes]),
      ).single;
    }

    expect(item([8, 7, 98, 1, 55]).interactionCid, 42);
    expect(item([98, 1, 55]).id, '7');
    expect(item([8, 7, 98, 1, 56]).interactionCid, isNull);
    expect(item([8, 7, ..._varint(27 << 3), 3]).interactionCid, isNull);
    expect(item([8, 7, ..._varint(25 << 3), 2]).interactionCid, isNull);
  });
  for (final count in [6000, 6001, 12801]) {
    test('dense $count-element reply keeps every valid item', () {
      final items = decodeDanmakuSegment(_segment(count));
      expect(items.length, count);
      expect(items.first.id, '1');
      expect(items.last.id, '$count');
      expect(items.map((item) => item.id).toSet(), hasLength(count));
      for (var minute = 0; minute < 6; minute++) {
        expect(
          items.where((item) => item.progress.inMinutes == minute).length,
          greaterThan(950),
        );
      }
    });
  }

  test('memory pressure thins the entire reply and preserves both ends', () {
    final bytes = _segment(70000);
    final items = decodeDanmakuSegment(bytes);
    expect(bytes.length, lessThan(8 * 1024 * 1024));
    expect(items.first.id, '1');
    expect(items.last.id, '70000');
    expect(items.length, inInclusiveRange(16000, 32768));
    for (var minute = 0; minute < 6; minute++) {
      expect(
        items.where((item) => item.progress.inMinutes == minute).length,
        greaterThan(2500),
      );
    }
  });

  test('retained text is charged separately from discarded wire fields', () {
    const count = 12000;
    final bytes = _segment(count, contentBytes: 320);
    expect(bytes.length, lessThan(8 * 1024 * 1024));
    final items = decodeDanmakuSegment(bytes);
    expect(items.length, lessThan(count));
    expect(items.first.id, '1');
    expect(items.last.id, '$count');
    final retainedBytes = items.fold<int>(
      0,
      (sum, item) => sum + 256 + 2 * (item.id.length + item.content.length),
    );
    expect(retainedBytes, lessThanOrEqualTo(8 * 1024 * 1024));
  });

  test('memory pressure still rejects malformed unretained elements', () {
    final bytes = _segment(40000, invalidContentAt: 39997);
    expect(() => decodeDanmakuSegment(bytes), throwsA(isA<ApiFailure>()));
    expect(
      () => decodeDanmakuSegment(
        Uint8List.fromList([..._segment(6001), 10, 8, 58]),
      ),
      throwsA(isA<ApiFailure>()),
    );
  });

  for (final count in [9669, 16001]) {
    test('multi-MiB $count-element reply retains every valid item', () {
      final bytes = _segment(count, metadataBytes: 320);
      expect(bytes.length, greaterThan((count == 9669 ? 2 : 4) * 1024 * 1024));
      expect(bytes.length, lessThan(8 * 1024 * 1024));
      final items = decodeDanmakuSegment(bytes);
      expect(items, hasLength(count));
      expect(items.first.id, '1');
      expect(items.last.id, '$count');
      expect(items.map((item) => item.id).toSet(), hasLength(count));
      for (var minute = 0; minute < 6; minute++) {
        expect(
          items.where((item) => item.progress.inMinutes == minute).length,
          greaterThan(950),
        );
      }
    });
  }

  for (final bounded in [false, true]) {
    for (final count in [9669, 16001]) {
      test(
        'multi-MiB $count-element API read decodes with bounded=$bounded',
        () async {
          final bytes = _segment(count, metadataBytes: 320);
          final transport = bounded
              ? _BoundedSegmentTransport(bytes)
              : _SegmentTransport(bytes);
          final client = BiliApiClient(transport: transport);
          addTearDown(client.close);
          final items = await client.getDanmakuSegment('42560392051', 1);
          expect(items, hasLength(count));
          expect(items.first.id, '1');
          expect(items.last.id, '$count');
          expect(transport.calls, 1);
          if (transport is _BoundedSegmentTransport) {
            expect(transport.byteLimit, 8 * 1024 * 1024);
          }
        },
      );
    }

    test(
      'oversized API read fails before decode with bounded=$bounded',
      () async {
        final bytes = Uint8List(8 * 1024 * 1024 + 1);
        final transport = bounded
            ? _BoundedSegmentTransport(bytes)
            : _SegmentTransport(bytes);
        final client = BiliApiClient(
          transport: transport,
          danmakuDecoder: (_) async => fail('Oversized reply must not decode'),
        );
        addTearDown(client.close);
        await expectLater(
          client.getDanmakuSegment('42560392051', 1),
          throwsA(
            isA<ApiFailure>()
                .having(
                  (e) => e.category,
                  'category',
                  ApiFailureCategory.protocol,
                )
                .having((e) => e.endpointId, 'endpoint', 'danmaku_segment'),
          ),
        );
        expect(transport.calls, 1);
      },
    );
  }

  test('multi-MiB reply still validates malformed elements', () {
    expect(
      () => decodeDanmakuSegment(
        _segment(9669, metadataBytes: 320, invalidContentAt: 9666),
      ),
      throwsA(isA<ApiFailure>()),
    );
  });

  test('element and string budgets remain bounded', () {
    for (final size in [1025, 4097]) {
      expect(
        () => decodeDanmakuSegment(_segment(2, metadataBytes: size)),
        throwsA(isA<ApiFailure>()),
      );
    }
  });

  test('oversized replies fail at the eight-MiB byte budget', () {
    expect(
      () => decodeDanmakuSegment(Uint8List(8 * 1024 * 1024 + 1)),
      throwsA(isA<ApiFailure>()),
    );
  });
}

// Handwritten, synthetic wire data; no account or real comment contents.
Uint8List _segment(
  int count, {
  int? invalidContentAt,
  int metadataBytes = 0,
  int contentBytes = 1,
}) {
  final bytes = BytesBuilder(copy: false);
  for (var index = 0; index < count; index++) {
    final element = [
      8,
      ..._varint(index + 1),
      16,
      ..._varint(index * 359999 ~/ (count - 1)),
      24,
      1,
      58,
      ..._varint(contentBytes),
      index == invalidContentAt ? 255 : 65,
      if (contentBytes > 1) ...List.filled(contentBytes - 1, 65),
      if (metadataBytes > 0) ...[
        ..._varint((22 << 3) | 2),
        ..._varint(metadataBytes),
        ...List.filled(metadataBytes, 65),
      ],
    ];
    bytes.add([10, ..._varint(element.length), ...element]);
  }
  return bytes.takeBytes();
}

List<int> _varint(int value) {
  final bytes = <int>[];
  while (value >= 128) {
    bytes.add((value & 127) | 128);
    value >>= 7;
  }
  return [...bytes, value];
}

class _SegmentTransport implements ApiTransport {
  _SegmentTransport(this.bytes);
  final Uint8List bytes;
  var calls = 0;

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    calls++;
    return ApiHttpResponse(200, bytes, const {});
  }
}

final class _BoundedSegmentTransport extends _SegmentTransport
    implements ApiBoundedTransport {
  _BoundedSegmentTransport(super.bytes);
  int? byteLimit;

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async => fail('Danmaku must use the bounded transport when available');

  @override
  Future<ApiHttpResponse> getBounded(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    required int maxBytes,
    ApiCancellation? cancellation,
  }) async {
    calls++;
    byteLimit = maxBytes;
    if (bytes.length > maxBytes) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'transport');
    }
    return ApiHttpResponse(200, bytes, const {});
  }
}
