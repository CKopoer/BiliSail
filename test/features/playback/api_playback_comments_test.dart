import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/data/api_playback_repository.dart';
import 'package:bilisail/features/playback/domain/comment_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final count in [4, 10000]) {
    test(
      'repository preserves $count wire items and indexes the same events for playback',
      () async {
        final bytes = _segment(count);
        expect(bytes.length > 32 * 1024, count == 10000);
        final requests = ApiRequests();
        final client = BiliApiClient(
          transport: _SegmentTransport(bytes),
          sessionProvider: requests,
        );
        addTearDown(client.close);
        final repository = ApiPlaybackRepository(client, requests);
        final comments = await repository.comments(
          '123',
          1,
          cancellation: RequestCancellation(),
        );
        expect(comments, hasLength(count));
        expect(comments.first.id, '1');
        expect(comments.first.interactionCid, 123);
        expect(comments.last.id, '$count');
        expect(comments.first.mode, 5);
        expect(comments.first.weight, 8);
        expect(comments.first.colorful, isTrue);
        expect(comments.first.color, 0x123456);
        expect(comments.first.fontSize, 30);
        expect(comments.first.text, 'A');
        final segment = await CommentSegment.load(
          repository,
          '123',
          1,
          cancellation: RequestCancellation(),
        );
        final chronological = segment.between(
          Duration.zero,
          Duration(milliseconds: count),
        );
        expect(
          chronological.map((item) => item.id),
          orderedEquals([
            for (var i = count - 2; i >= 0; i -= 2) ...[
              comments[i].id,
              comments[i + 1].id,
            ],
          ]),
        );
        // Keep the existing fixed-length List contract for raw reads.
        comments[0] = comments.last;
        expect(comments.first, same(comments.last));
        expect(() => comments.add(comments.last), throwsUnsupportedError);
      },
    );
  }
}

// Protobuf elements in descending time order with two IDs per timestamp.
Uint8List _segment(int count) {
  final bytes = BytesBuilder();
  for (var i = 0; i < count; i++) {
    final element = [
      8,
      ..._varint(i + 1),
      16,
      ..._varint((count - i - 1) ~/ 2),
      24,
      5,
      32,
      30,
      40,
      ..._varint(0x123456),
      58,
      1,
      65,
      72,
      8,
      ..._varint(24 << 3),
      ..._varint(60001),
      ..._varint(26 << 3),
      123,
    ];
    bytes.add([10, element.length, ...element]);
  }
  return bytes.takeBytes();
}

Iterable<int> _varint(int value) sync* {
  while (value >= 128) {
    yield (value & 127) | 128;
    value >>= 7;
  }
  yield value;
}

final class _SegmentTransport implements ApiTransport {
  _SegmentTransport(this.bytes);
  final Uint8List bytes;

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async => ApiHttpResponse(200, bytes, const {});
}
