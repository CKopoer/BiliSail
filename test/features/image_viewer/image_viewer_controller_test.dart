import 'dart:async';
import 'dart:typed_data';

import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/image_export_service.dart';
import 'package:bilisail/domain/viewer_image_cache.dart';
import 'package:bilisail/features/image_viewer/application/image_viewer_controller.dart';
import 'package:bilisail/features/image_viewer/domain/original_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class StateProviderForTest extends Notifier<int> {
  @override
  int build() => 0;
  void change() => state++;
}

final sessionProvider = NotifierProvider<StateProviderForTest, int>(
  StateProviderForTest.new,
);

void main() {
  final sources = [
    Uri.parse('https://i0.hdslb.com/a.png'),
    Uri.parse('https://i0.hdslb.com/b.png'),
  ];
  final image = OriginalImage(
    bytes: Uint8List.fromList([1, 2, 3]),
    width: 24,
    height: 16,
  );
  late _Repository repository;
  late ProviderContainer container;
  late ImageViewerRequest request;
  late ImageViewerController controller;
  late _ExportService exporter;
  setUp(() {
    repository = _Repository();
    exporter = _ExportService();
    request = ImageViewerRequest(sources, 0);
    container = ProviderContainer(
      overrides: [
        originalImageRepositoryProvider.overrideWithValue(repository),
        imageExportServiceProvider.overrideWithValue(exporter),
        imageViewerSessionProvider.overrideWith(
          (ref) => ref.watch(sessionProvider),
        ),
      ],
    );
    container.listen(imageViewerControllerProvider(request), (_, _) {});
    controller = container.read(
      imageViewerControllerProvider(request).notifier,
    );
  });
  tearDown(() => container.dispose());

  group('automatic gallery', () {
    late _AutomaticRepository automatic;
    late ViewerImageCache cache;
    late List<Uri> pages;
    late ProviderContainer scope;
    late ImageViewerController viewer;

    ImageViewerController open(int index) {
      final request = ImageViewerRequest(
        pages,
        index,
        cache: cache,
        findPreview: (_) => (image: image, isOriginal: false),
      );
      final provider = imageViewerControllerProvider(request);
      scope.listen(provider, (_, _) {});
      return scope.read(provider.notifier);
    }

    setUp(() {
      automatic = _AutomaticRepository();
      cache = ViewerImageCache(maxBytes: 1024);
      pages = [...sources, Uri.https('i0.hdslb.com', '/c.png')];
      scope = ProviderContainer(
        overrides: [
          originalImageRepositoryProvider.overrideWithValue(automatic),
          imageViewerSessionProvider.overrideWith(
            (ref) => ref.watch(sessionProvider),
          ),
        ],
      );
      viewer = open(1);
    });
    tearDown(() => scope.dispose());

    test(
      'pressure drops neighbors but preserves the selected original',
      () async {
        final current = viewer.load();
        automatic.calls.single.result.complete(image);
        await current;
        final left = viewer.prepareAdjacent(0);
        automatic.calls.last.result.complete(image);
        await left;
        expect(viewer.cachedPreview(0)?.image, same(image));
        final right = viewer.prepareAdjacent(2);
        cache.close();
        viewer.trimInactiveImages();
        expect(automatic.calls.last.cancel.isCancelled, isTrue);
        automatic.calls.last.result.complete(image);
        await right;
        // The list can still supply its low-resolution preview.
        expect(viewer.cachedPreview(0)?.isOriginal, isFalse);
        expect(viewer.cachedPreview(2)?.isOriginal, isFalse);
        expect(viewer.cachedPreview(1)?.image, same(image));
        expect(viewer.state.image, same(image));
        expect(viewer.state.index, 1);
      },
    );

    test(
      'selection adopts a pending neighbor and cancels the old page',
      () async {
        final current = viewer.load();
        final neighbor = viewer.prepareAdjacent(2);
        final again = viewer.prepareAdjacent(2);
        final selected = viewer.load(2);
        viewer.trimInactiveImages();
        expect(automatic.calls.map((read) => read.source), [
          pages[1],
          pages[2],
        ]);
        expect(automatic.calls.first.cancel.isCancelled, isTrue);
        expect(automatic.calls.last.cancel.isCancelled, isFalse);
        automatic.calls.first.result.complete(image);
        automatic.calls.last.result.complete(image);
        await Future.wait([current, selected, neighbor, again]);
        expect(cache.lookup(pages[1]), isNull);
        expect(cache.lookup(pages[2])?.isOriginal, isTrue);
        expect(viewer.state.index, 2);
        expect(viewer.state.isOriginal, isTrue);
        expect(automatic.sources, isEmpty);
      },
    );

    test(
      'reversal and a late error cannot cancel the newer same-URL read',
      () async {
        final right = viewer.prepareAdjacent(2);
        final left = viewer.prepareAdjacent(0);
        final back = viewer.prepareAdjacent(2);
        expect(
          automatic.calls.take(2).every((r) => r.cancel.isCancelled),
          isTrue,
        );
        automatic.calls.first.result.completeError(TimeoutException('old'));
        automatic.calls[1].result.complete(image);
        await Future.wait([right, left]);
        expect(cache.lookup(pages[0]), isNull);
        final selected = viewer.load(2);
        expect(automatic.calls, hasLength(3));
        automatic.calls.last.result.complete(image);
        await Future.wait([back, selected]);
        expect(viewer.state.isOriginal, isTrue);
        expect(viewer.state.message, isNull);
      },
    );

    test(
      'a deferred neighbor upgrades the tile to a reusable fitted preview',
      () async {
        final neighbor = viewer.prepareAdjacent(2);
        automatic.calls.single.result.complete(null);
        await neighbor;
        expect(automatic.sources, isEmpty);
        final selected = viewer.load(2);
        await scope.pump();
        expect(automatic.calls, hasLength(1));
        expect(automatic.sources, [viewer.request.previewSource(2)]);
        expect(viewer.state.image, same(image));
        final fitted = OriginalImage(
          bytes: Uint8List(8),
          width: 1280,
          height: 720,
        );
        automatic.pending.single.complete(fitted);
        await selected;
        final reopened = open(2);
        expect(reopened.state.image, same(fitted));
        expect(reopened.state.isOriginal, isFalse);
        expect(reopened.state.loading, isFalse);
        final manual = reopened.loadOriginal();
        automatic.pending.last.complete(image);
        await manual;
        expect(open(2).state.isOriginal, isTrue);
        expect(automatic.calls, hasLength(1));
      },
    );

    test('session change and disposal reject late prefetch results', () async {
      final neighbor = viewer.prepareAdjacent(2);
      scope.read(sessionProvider.notifier).change();
      scope.read(imageViewerSessionProvider);
      expect(automatic.calls.single.cancel.isCancelled, isTrue);
      automatic.calls.single.result.complete(image);
      await neighbor;
      expect(viewer.state.image, isNull);
      expect(cache.lookup(pages[2]), isNull);
      final closing = open(1).prepareAdjacent(0);
      scope.dispose();
      expect(automatic.calls.last.cancel.isCancelled, isTrue);
      automatic.calls.last.result.complete(image);
      await closing;
      expect(cache.lookup(pages[0]), isNull);
    });

    test(
      'private messages and signed URLs do not enter the shared cache',
      () async {
        pages = [
          Uri.https('message.biliimg.com', '/image.jpg'),
          Uri.https('i0.hdslb.com', '/a.jpg', {'signed': 'yes'}),
        ];
        final private = open(0);
        await private.prepareAdjacent(1);
        expect(automatic.calls, isEmpty);
        for (var index = 0; index < pages.length; index++) {
          final load = private.load(index);
          automatic.calls.last.result.complete(image);
          await load;
          expect(private.state.isOriginal, isTrue);
          expect(cache.lookup(pages[index]), isNull);
        }
      },
    );
  });

  Future<void> load() async {
    final pending = controller.load();
    repository.pending.last.complete(image);
    await pending;
  }

  test('preview loads first; original is explicit and single flight', () async {
    await load();
    expect(repository.sources, [request.previewSource(0)]);
    var state = container.read(imageViewerControllerProvider(request));
    expect(state.isOriginal, isFalse);
    final original = controller.loadOriginal();
    await controller.loadOriginal();
    expect(repository.sources, [request.previewSource(0), sources[0]]);
    state = container.read(imageViewerControllerProvider(request));
    expect(state.loading, isTrue);
    expect(state.image, image);
    repository.pending.last.complete(image);
    await original;
    state = container.read(imageViewerControllerProvider(request));
    expect(state.isOriginal, isTrue);
    await controller.loadOriginal();
    expect(repository.sources, hasLength(2));
    final next = controller.load(1);
    expect(repository.sources.last, request.previewSource(1));
    expect(
      container.read(imageViewerControllerProvider(request)).image,
      isNull,
    );
    repository.pending.last.complete(image);
    await next;
    expect(
      container.read(imageViewerControllerProvider(request)).isOriginal,
      isFalse,
    );
  });

  test('returning to a manual original cancels the pending page and restores its bytes', () async {
    await load();
    final upgrade = controller.loadOriginal();
    final original = OriginalImage(
      bytes: Uint8List.fromList([4, 5, 6]),
      width: 48,
      height: 32,
    );
    repository.pending.last.complete(original);
    await upgrade;

    final next = controller.load(1);
    final pending = repository.pending.last;
    final cancellation = repository.reads.last;
    final back = controller.load(0);
    var state = container.read(imageViewerControllerProvider(request));
    expect(cancellation.isCancelled, isTrue);
    expect(state.loading, isFalse);
    expect(state.isOriginal, isTrue);
    expect(state.image, same(original));
    pending.complete(image);
    await Future.wait([next, back]);
    expect(
      container.read(imageViewerControllerProvider(request)).image,
      same(original),
    );
    expect(repository.sources, [
      request.previewSource(0),
      sources[0],
      request.previewSource(1),
    ]);

    container.read(sessionProvider.notifier).change();
    container.read(imageViewerSessionProvider);
    final reload = controller.load();
    expect(repository.sources.last, request.previewSource(0));
    repository.pending.last.complete(image);
    await reload;
    state = container.read(imageViewerControllerProvider(request));
    expect(state.isOriginal, isFalse);
    expect(state.image, same(image));
  });

  test(
    'failed original keeps preview and retry targets the original',
    () async {
      await load();
      final original = controller.loadOriginal();
      repository.pending.last.completeError(TimeoutException('test'));
      await original;
      var state = container.read(imageViewerControllerProvider(request));
      expect(state.image, image);
      expect(state.isOriginal, isFalse);
      expect(state.message, '原图加载超时，请重试');
      final retry = controller.retry();
      expect(repository.sources.last, sources[0]);
      repository.pending.last.complete(image);
      await retry;
      state = container.read(imageViewerControllerProvider(request));
      expect(state.isOriginal, isTrue);
      expect(state.message, isNull);
    },
  );

  test(
    'switch cancels original upgrade and ignores its late response',
    () async {
      await load();
      final original = controller.loadOriginal();
      final cancelled = repository.reads.last;
      final next = controller.load(1);
      expect(cancelled.isCancelled, isTrue);
      repository.pending[2].complete(image);
      await next;
      repository.pending[1].complete(image);
      await original;
      final state = container.read(imageViewerControllerProvider(request));
      expect(state.index, 1);
      expect(state.isOriginal, isFalse);
      expect(repository.sources, [
        request.previewSource(0),
        sources[0],
        request.previewSource(1),
      ]);
    },
  );

  test(
    'URLs without a safe CDN preview load directly without an upgrade',
    () async {
      final direct = ImageViewerRequest([
        Uri.parse('https://i0.hdslb.com/a.png?signature=example'),
      ], 0);
      final subscription = container.listen(
        imageViewerControllerProvider(direct),
        (_, _) {},
      );
      final directController = container.read(
        imageViewerControllerProvider(direct).notifier,
      );
      final pending = directController.load();
      repository.pending.last.complete(image);
      await pending;
      expect(repository.sources, direct.images);
      expect(
        container.read(imageViewerControllerProvider(direct)).isOriginal,
        isTrue,
      );
      await directController.loadOriginal();
      expect(repository.sources, hasLength(1));
      subscription.close();
    },
  );

  test(
    'large albums evict the least recently viewed original by byte size',
    () async {
      final pages = ImageViewerRequest(
        List.generate(5, (i) => Uri.https('message.biliimg.com', '/$i.jpg')),
        0,
      );
      final provider = imageViewerControllerProvider(pages);
      final subscription = container.listen(provider, (_, _) {});
      final viewer = container.read(provider.notifier);
      final bytes = Uint8List(32 * 1024 * 1024);
      Future<void> download(int index) async {
        final pending = viewer.load(index);
        expect(repository.sources.last, pages.images[index]);
        repository.pending.last.complete(
          OriginalImage(bytes: bytes, width: 24, height: 16),
        );
        await pending;
      }

      for (var i = 0; i < 4; i++) {
        await download(i);
      }
      await viewer.load(0);
      await download(4);
      await viewer.load(0);
      await download(1);
      expect(repository.sources, [...pages.images, pages.images[1]]);

      subscription.close();
      await container.pump();
      container.listen(provider, (_, _) {});
      final reopened = container.read(provider.notifier).load();
      expect(repository.sources.last, pages.images.first);
      repository.pending.last.complete(image);
      await reopened;
    },
  );

  test('export ignores loading, uses the displayed image and prevents duplicate writes', () async {
    await controller.export(save: true);
    expect(exporter.bytes, isEmpty);
    await load();
    final saving = controller.export(save: true);
    await controller.export(save: false);
    expect(exporter.bytes, [image.bytes]);
    expect(
      container.read(imageViewerControllerProvider(request)).exporting,
      isTrue,
    );
    exporter.saved.complete('Pictures/BiliSail/current.png');
    await saving;
    expect(
      container.read(imageViewerControllerProvider(request)).exportMessage,
      contains('Pictures/BiliSail/current.png'),
    );
    await controller.export(save: false);
    expect(exporter.bytes, [image.bytes, image.bytes]);
    expect(
      container.read(imageViewerControllerProvider(request)).exportMessage,
      contains('已复制'),
    );
  });

  test('switching image suppresses stale export feedback without replacing the new image', () async {
    await load();
    final saving = controller.export(save: true);
    final next = controller.load(1);
    repository.pending.last.complete(image);
    await next;
    exporter.saved.complete('old.png');
    await saving;
    final state = container.read(imageViewerControllerProvider(request));
    expect(state.index, 1);
    expect(state.image, image);
    expect(state.exportMessage, isNull);
    expect(state.exporting, isFalse);
  });

  test('failed export permits retry and hides native error details', () async {
    await load();
    final saving = controller.export(save: true);
    exporter.saved.completeError(StateError('private local path'));
    await saving;
    final state = container.read(imageViewerControllerProvider(request));
    expect(state.exporting, isFalse);
    expect(state.exportMessage, contains('保存失败'));
    expect(state.exportMessage, isNot(contains('private')));
    await controller.export(save: false);
    expect(
      container.read(imageViewerControllerProvider(request)).exportMessage,
      contains('已复制'),
    );
  });

  test('session change and close safely ignore export completion', () async {
    await load();
    final saving = controller.export(save: true);
    container.read(sessionProvider.notifier).change();
    container.read(imageViewerSessionProvider);
    exporter.saved.complete('old.png');
    await saving;
    expect(
      container.read(imageViewerControllerProvider(request)).image,
      isNull,
    );
    expect(
      container.read(imageViewerControllerProvider(request)).exportMessage,
      isNull,
    );
    await load();
    exporter.saved = Completer<String>();
    final closing = controller.export(save: true);
    container.dispose();
    exporter.saved.complete('closed.png');
    await closing;
  });

  test(
    'switch cancels original and late old response cannot replace next image',
    () async {
      final first = controller.load();
      final second = controller.load(1);
      expect(repository.reads.first.isCancelled, isTrue);
      repository.pending[1].complete(image);
      await second;
      repository.pending.first.complete(image);
      await first;
      final state = container.read(imageViewerControllerProvider(request));
      expect(state.index, 1);
      expect(state.image, image);
      expect(repository.sources, [
        request.previewSource(0),
        request.previewSource(1),
      ]);
    },
  );

  test(
    'same pending image is single flight; error permits explicit retry',
    () async {
      final read = controller.load();
      await controller.load();
      expect(repository.pending, hasLength(1));
      repository.pending.first.completeError(TimeoutException('test'));
      await read;
      expect(
        container.read(imageViewerControllerProvider(request)).message,
        contains('超时'),
      );
      final retry = controller.load();
      repository.pending.last.complete(image);
      await retry;
      expect(
        container.read(imageViewerControllerProvider(request)).image,
        image,
      );
    },
  );

  test(
    'closing and account scope changes cancel downloads and release image',
    () async {
      final read = controller.load();
      container.read(sessionProvider.notifier).change();
      container.read(imageViewerSessionProvider);
      expect(repository.reads.first.isCancelled, isTrue);
      repository.pending.first.complete(image);
      await read;
      expect(
        container.read(imageViewerControllerProvider(request)).image,
        isNull,
      );
      final next = controller.load();
      container.dispose();
      expect(repository.reads.last.isCancelled, isTrue);
      repository.pending.last.complete(image);
      await next;
    },
  );
}

class _ExportService implements ImageExportService {
  final bytes = <Uint8List>[];
  var saved = Completer<String>();
  @override
  bool get supported => true;
  @override
  Future<String> save(Uint8List data) {
    bytes.add(data);
    return saved.future;
  }

  @override
  Future<void> copy(Uint8List data) async {
    bytes.add(data);
  }
}

class _Repository implements OriginalImageRepository {
  final reads = <RequestCancellation>[];
  final pending = <Completer<OriginalImage>>[];
  final sources = <Uri>[];
  @override
  Future<OriginalImage> load(Uri source, RequestCancellation cancellation) {
    sources.add(source);
    reads.add(cancellation);
    final result = Completer<OriginalImage>();
    pending.add(result);
    return result.future;
  }
}

class _AutomaticRepository extends _Repository
    implements AutomaticOriginalImageRepository {
  final calls =
      <
        ({
          Uri source,
          RequestCancellation cancel,
          Completer<OriginalImage?> result,
        })
      >[];

  @override
  Future<OriginalImage?> loadAutomatically(
    Uri source,
    RequestCancellation cancellation,
  ) {
    final result = Completer<OriginalImage?>();
    calls.add((source: source, cancel: cancellation, result: result));
    return result.future;
  }
}
