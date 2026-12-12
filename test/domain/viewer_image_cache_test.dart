import 'dart:typed_data';

import 'package:bilisail/core/presentation/app_image_provider.dart';
import 'package:bilisail/core/storage/image_byte_cache.dart';
import 'package:bilisail/domain/original_image.dart';
import 'package:bilisail/domain/viewer_image_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Uri uri(int index) => Uri.https('i0.hdslb.com', '/$index.jpg');
  ImageViewerPreview item({int size = 8, bool original = true}) => (
    image: OriginalImage(bytes: Uint8List(size), width: 2, height: 2),
    isOriginal: original,
  );

  test(
    'charges encoded and warm frame bytes, evicts LRU and never downgrades',
    () {
      final removed = <OriginalImage>[];
      final cache = ViewerImageCache(
        maxBytes: 48,
        frameCost: viewerFrameCost,
        onEvict: removed.add,
      );
      final first = item();
      final second = item();
      cache.put(uri(0), first);
      cache.put(uri(1), second);
      expect(cache.lookup(uri(0)), first);
      cache.put(uri(2), item());
      expect(removed, [second.image]);
      expect(cache.lookup(uri(1)), isNull);
      cache.put(uri(0), item(original: false));
      cache.put(uri(0), item(size: 49));
      expect(cache.lookup(uri(0)), first);
      cache.close();
      cache.put(uri(3), item());
      expect(cache.lookup(uri(0)), isNull);
      expect(cache.lookup(uri(3)), isNull);
      expect(removed, hasLength(3));
    },
  );

  test('entry count is bounded and large frames are never kept warm', () {
    final cache = ViewerImageCache(maxBytes: 1024);
    for (var i = 0; i < 65; i++) {
      cache.put(uri(i), item());
    }
    expect(cache.lookup(uri(0)), isNull);
    expect(cache.lookup(uri(1)), isNotNull);
    expect(
      viewerFrameCost(
        OriginalImage(bytes: Uint8List(8), width: 4096, height: 2048),
      ),
      0,
    );
  });

  test(
    'session, cache policy, trim and TV economy retire old handles',
    () async {
      final cache = AppImageCache(
        ImageByteCache(
          directory: () async => throw StateError('no disk access'),
        ),
      );
      addTearDown(cache.close);
      final session = cache.viewerImages!;
      session.put(uri(1), item());
      await cache.clearSession('guest');
      expect(session.isClosed, isTrue);
      session.put(uri(1), item());
      expect(session.lookup(uri(1)), isNull);
      final guest = cache.viewerImages!;
      await cache.changeScope('other');
      expect(guest.isClosed, isTrue);
      final active = cache.viewerImages!;
      cache.trimInactiveImages();
      expect(active.isClosed, isTrue);
      final trimmed = cache.viewerImages!;
      cache.enabled = false;
      expect(trimmed.isClosed, isTrue);
      expect(cache.viewerImages, isNull);
      cache.enabled = true;
      final enabled = cache.viewerImages!;
      cache.setDisplayBudget(television: true, economy: true);
      expect(enabled.isClosed, isTrue);
      expect(cache.viewerImages, isNull);
      cache.setDisplayBudget(television: true, economy: false);
      expect(cache.viewerImages?.lookup(uri(1)), isNull);
    },
  );
}
