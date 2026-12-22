import '../../support/material_tooltip_finder.dart';

import '../../support/input_test_app.dart';

import 'package:bilisail/core/presentation/television_scope.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:bilisail/core/presentation/app_image_provider.dart';
import 'package:bilisail/core/presentation/public_image_variant.dart';
import 'package:bilisail/core/storage/image_byte_cache.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/image_export_service.dart';
import 'package:bilisail/features/image_viewer/application/image_viewer_controller.dart';
import 'package:bilisail/features/image_viewer/data/network_original_image_repository.dart';
import 'package:bilisail/features/image_viewer/domain/original_image.dart';
import 'package:bilisail/shared/ui/app_network_image.dart';
import 'package:bilisail/shared/ui/image_viewer.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Uint8List> png({int width = 24, int height = 16}) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  if (data == null) throw StateError('PNG encoding failed');
  return data.buffer.asUint8List();
}

Uri preview(Uri source) =>
    publicImageThumbnail(source, width: 1280, resizeAnimated: true);

void main() {
  testWidgets('TV image panning and gallery changes stay separate', (
    tester,
  ) async {
    final bytes = await tester.runAsync(() => png(width: 24, height: 480));
    final repository = _Repository(
      OriginalImage(bytes: bytes!, width: 24, height: 480),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          originalImageRepositoryProvider.overrideWithValue(repository),
        ],
        child: TelevisionScope(
          enabled: true,
          safeInsetPercent: 4,
          economy: false,
          chooseMode: null,
          offerMode: null,
          child: MaterialApp(
            home: ImageViewer(
              request: ImageViewerRequest([
                Uri.parse('https://i0.hdslb.com/a.png'),
                Uri.parse('https://i0.hdslb.com/b.png'),
              ], 0),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(String label) async {
      Focus.of(tester.element(find.text(label))).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await press('适合宽度');
    final matrix = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(matrix.value.storage[13], 0);
    await press('平移图片');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(matrix.value.storage[13], lessThan(0));
    expect(find.text('1 / 2'), findsOneWidget);
    await press('结束平移');
    await tester.tap(findMaterialTooltip('下一张'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });

  testWidgets(
    'Windows image wheel uses normal zoom after refocus with stale Control',
    (tester) async {
      final bytes = await tester.runAsync(png);
      if (bytes == null) throw StateError('PNG missing');
      final repository = _Repository(
        OriginalImage(bytes: bytes, width: 24, height: 16),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            originalImageRepositoryProvider.overrideWithValue(repository),
          ],
          child: InputTestApp(
            home: ImageViewer(
              request: ImageViewerRequest([
                Uri.parse('https://i0.hdslb.com/a.png'),
              ], 0),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      final viewer = find.byType(InteractiveViewer);
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController;
      if (transform == null) throw StateError('Viewer transform missing');
      final initial = transform.value.clone();
      Future<void> wheel() async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: tester.getCenter(viewer),
            scrollDelta: const Offset(0, -40),
          ),
        );
        await tester.pump();
      }

      await wheel();
      final normalScale = transform.value.getMaxScaleOnAxis();
      expect(normalScale, greaterThan(initial.getMaxScaleOnAxis()));
      transform.value = initial.clone();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (final focused in [false, true]) {
        tester.binding.handleViewFocusChanged(
          ui.ViewFocusEvent(
            viewId: tester.view.viewId,
            state: focused
                ? ui.ViewFocusState.focused
                : ui.ViewFocusState.unfocused,
            direction: ui.ViewFocusDirection.undefined,
          ),
        );
        await tester.pump();
      }
      expect(HardwareKeyboard.instance.isControlPressed, isTrue);
      await wheel();
      expect(
        transform.value.getMaxScaleOnAxis(),
        closeTo(normalScale, .000001),
      );

      transform.value = initial.clone();
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlRight);
      await wheel();
      expect(transform.value.getMaxScaleOnAxis(), greaterThan(normalScale));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlRight);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
  testWidgets(
    'original data exceeds thumbnail cap, remains full size and is cancelled on close',
    (tester) async {
      final bytes = await tester.runAsync(png);
      if (bytes == null) throw StateError('PNG missing');
      final padded = Uint8List(5 * 1024 * 1024)..setAll(0, bytes);
      var maxBytes = 0;
      final repository = NetworkOriginalImageRepository(
        loader: (_, request) async {
          maxBytes = request.maxBytes;
          return padded;
        },
      );
      final result = await tester.runAsync(
        () => repository.load(
          Uri.parse('https://i0.hdslb.com/original.png'),
          RequestCancellation(),
        ),
      );
      expect(result?.bytes, padded);
      expect(result?.width, 24);
      expect(result?.height, 16);
      expect(maxBytes, NetworkOriginalImageRepository.maxBytes);
      final cancellation = RequestCancellation()..cancel();
      await expectLater(
        repository.load(
          Uri.parse('https://i0.hdslb.com/original.png'),
          cancellation,
        ),
        throwsException,
      );
    },
  );

  for (final size in [const Size(1100, 740), const Size(360, 640)]) {
    testWidgets(
      'viewer ${size.width} keeps original painting stable on hover',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final repository = _PendingRepository();
        final sources = await _openViewer(
          tester,
          repository,
          pending: true,
          exporter: _ExportService(),
        );
        final previewImage = (await _swipeRepository(tester)).image;
        repository.reads.single.result.complete(previewImage);
        await tester.pumpAndSettle();
        await tester.tap(find.text('查看原图'));
        await tester.pump();
        final bytes = await tester.runAsync(
          () => png(width: 2400, height: 1600),
        );
        if (bytes == null) throw StateError('PNG missing');
        repository.reads.last.result.complete(
          OriginalImage(bytes: bytes, width: 2400, height: 1600),
        );
        await tester.pumpAndSettle();
        final images = find.descendant(
          of: find.byType(ImageViewer),
          matching: find.byType(Image),
        );
        await tester.runAsync(
          () => Future.wait([
            for (final image in tester.widgetList<Image>(images))
              precacheImage(image.image, tester.element(images.first)),
          ]),
        );
        await tester.pumpAndSettle();
        final renderedImages = tester
            .renderObjectList<RenderImage>(find.byType(RawImage))
            .toList();
        expect(renderedImages, hasLength(2));
        expect(renderedImages.every((image) => image.image != null), isTrue);
        final transform = tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!;
        final fitted = transform.value.clone();
        expect(fitted.getMaxScaleOnAxis(), lessThan(1));

        final paints = <RenderObject>[];
        final previous = debugOnProfilePaint;
        debugOnProfilePaint = (object) {
          previous?.call(object);
          paints.add(object);
        };
        try {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          for (final tooltip in ['保存图片', '复制图片', '适应窗口', '实际大小', '缩小', '放大']) {
            paints.clear();
            await mouse.moveTo(tester.getCenter(findMaterialTooltip(tooltip)));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 80));
            await tester.pump(const Duration(milliseconds: 600));
            await tester.pumpAndSettle();
            expect(
              paints,
              isNotEmpty,
              reason: 'The hover animation must paint',
            );
            expect(
              paints.where(renderedImages.contains),
              isEmpty,
              reason: 'Hovering $tooltip must not repaint the image or blur',
            );
          }
          expect(transform.value, fitted);
          expect(repository.sources, [preview(sources[1]), sources[1]]);
          expect(find.text('2 / 3'), findsOneWidget);
          paints.clear();
          await tester.tap(findMaterialTooltip('放大'));
          await tester.pumpAndSettle();
          expect(
            transform.value.getMaxScaleOnAxis(),
            greaterThan(fitted.getMaxScaleOnAxis()),
          );
          expect(paints.where(renderedImages.contains), isNotEmpty);
          await tester.tap(findMaterialTooltip('下一张'));
          await tester.pump();
          repository.reads.last.result.complete(previewImage);
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('预览图 3'), findsOneWidget);
          expect(repository.sources.last, preview(sources[2]));
          expect(tester.takeException(), isNull);
        } finally {
          debugOnProfilePaint = previous;
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('viewer ${size.width} requests original only after tapping', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = _PendingRepository();
      final sources = await _openViewer(
        tester,
        repository,
        pending: true,
        exporter: _ExportService(),
      );
      final image = (await _swipeRepository(tester)).image;
      repository.reads.single.result.complete(image);
      await tester.pumpAndSettle();
      expect(repository.sources, [preview(sources[1])]);
      expect(find.text('查看原图'), findsOneWidget);
      expect(findMaterialTooltip('保存预览图'), findsOneWidget);
      expect(findMaterialTooltip('复制预览图'), findsOneWidget);
      await tester.tap(find.text('查看原图'));
      await tester.pump();
      expect(repository.sources, [preview(sources[1]), sources[1]]);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('正在加载原图…'), findsOneWidget);
      // A failed upgrade leaves the preview usable and permits explicit retry.
      repository.reads.last.result.completeError(TimeoutException('test'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('原图加载超时，请重试'), findsOneWidget);
      await tester.tap(find.text('查看原图'));
      await tester.pump();
      repository.reads.last.result.complete(image);
      await tester.pumpAndSettle();
      expect(repository.sources, [preview(sources[1]), sources[1], sources[1]]);
      expect(find.text('查看原图'), findsNothing);
      expect(findMaterialTooltip('保存图片'), findsOneWidget);
      expect(findMaterialTooltip('复制图片'), findsOneWidget);
      expect(find.text('原图加载超时，请重试'), findsNothing);
      await tester.tap(findMaterialTooltip('下一张'));
      await tester.pump();
      expect(repository.sources.last, preview(sources[2]));
      expect(find.text('查看原图'), findsOneWidget);
      await tester.tap(findMaterialTooltip('关闭图片'));
      await tester.pumpAndSettle();
      expect(repository.reads.last.cancellation.isCancelled, isTrue);
      repository.reads.last.result.complete(image);
      await tester.pump();
      expect(find.byType(ImageViewer), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('viewer ${size.width} swipes between fitted images', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = await _swipeRepository(tester);
      final sources = await _openViewer(tester, repository);
      final viewport = find.byType(InteractiveViewer);
      final transform = tester
          .widget<InteractiveViewer>(viewport)
          .transformationController!;
      final fitted = transform.value.clone();
      expect(fitted.getMaxScaleOnAxis(), lessThan(1));

      Future<void> swipe(Offset delta) async {
        await tester.drag(viewport, delta);
        await tester.pumpAndSettle();
      }

      final initialCenter = tester.getCenter(viewport);
      final drag = await tester.startGesture(initialCenter);
      await drag.moveBy(const Offset(-80, 0));
      await tester.pump();
      expect(tester.getCenter(viewport).dx, closeTo(initialCenter.dx - 80, 1));
      expect(find.text('2 / 3'), findsOneWidget);
      await drag.moveBy(const Offset(-40, 0));
      await tester.pump();
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));
      expect(tester.getCenter(viewport).dx, lessThan(initialCenter.dx - 120));
      expect(find.text('2 / 3'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(repository.sources, [preview(sources[1]), preview(sources[2])]);
      await swipe(const Offset(-120, 0));
      expect(find.text('3 / 3'), findsOneWidget);
      expect(repository.sources, hasLength(2));
      await swipe(const Offset(120, 0));
      expect(find.text('2 / 3'), findsOneWidget);
      await swipe(const Offset(120, 0));
      expect(find.text('1 / 3'), findsOneWidget);
      await swipe(const Offset(120, 0));
      expect(find.text('1 / 3'), findsOneWidget);
      expect(repository.sources, hasLength(4));

      for (final delta in [
        const Offset(-30, 0),
        const Offset(0, -140),
        const Offset(-100, -140),
      ]) {
        await swipe(delta);
        expect(find.text('1 / 3'), findsOneWidget);
        expect(transform.value, fitted);
      }
      final cancelled = await tester.startGesture(tester.getCenter(viewport));
      await cancelled.moveBy(const Offset(-120, 0));
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(repository.sources, hasLength(4));
      expect(find.byType(ImageViewer), findsOneWidget);

      await swipe(const Offset(-120, 0));
      expect(find.text('2 / 3'), findsOneWidget);
      expect(transform.value, fitted);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'viewer ${size.width} double tap zooms at the tapped point and restores fit',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final repository = await _swipeRepository(tester);
        await _openViewer(tester, repository);
        final viewer = find.byType(InteractiveViewer);
        final transform = tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!;
        final fitted = transform.value.clone();
        final viewport = tester.getRect(viewer);
        final point = viewport.center + const Offset(60, -30);
        final focus = transform.toScene(point - viewport.topLeft);

        await _startDoubleTap(tester, point);
        final fit = fitted.getMaxScaleOnAxis();
        expect(transform.value, fitted);
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          transform.value.getMaxScaleOnAxis(),
          inExclusiveRange(fit, fit * 2),
        );
        expect(
          transform.toScene(point - viewport.topLeft),
          offsetMoreOrLessEquals(focus),
        );
        await tester.pumpAndSettle();
        expect(transform.value.getMaxScaleOnAxis(), closeTo(fit * 2, .000001));
        expect(
          transform.toScene(point - viewport.topLeft),
          offsetMoreOrLessEquals(focus),
        );
        await tester.drag(viewer, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);

        final panned = transform.value.clone();
        await _startDoubleTap(tester, viewport.center);
        expect(transform.value, panned);
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          transform.value.getMaxScaleOnAxis(),
          inExclusiveRange(fit, fit * 2),
        );
        expect(
          transform.value.storage[12],
          inExclusiveRange(panned.storage[12], fitted.storage[12]),
        );
        await tester.pumpAndSettle();
        expect(transform.value, fitted);
        expect(repository.sources, hasLength(1));
        await tester.drag(viewer, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(find.text('3 / 3'), findsOneWidget);
      },
    );

    testWidgets(
      'viewer ${size.width} preserves pinch zoom and enlarged panning',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final repository = await _swipeRepository(tester);
        await _openViewer(tester, repository);
        final viewport = find.byType(InteractiveViewer);
        final transform = tester
            .widget<InteractiveViewer>(viewport)
            .transformationController!;
        final fitted = transform.value.clone();

        await tester.tap(findMaterialTooltip('放大'));
        await tester.pump();
        final enlarged = transform.value.clone();
        await tester.drag(viewport, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);
        expect(
          transform.value.getTranslation().x,
          lessThan(enlarged.getTranslation().x),
        );
        expect(
          transform.value.getMaxScaleOnAxis(),
          closeTo(enlarged.getMaxScaleOnAxis(), .000001),
        );
        await tester.tap(findMaterialTooltip('适应窗口'));
        await tester.pumpAndSettle();

        final center = tester.getCenter(viewport);
        final first = await tester.startGesture(center - const Offset(40, 0));
        final second = await tester.startGesture(
          center + const Offset(40, 0),
          pointer: 2,
        );
        await first.moveTo(center - const Offset(100, 0));
        await second.moveTo(center + const Offset(100, 0));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          transform.value.getMaxScaleOnAxis(),
          greaterThan(fitted.getMaxScaleOnAxis()),
        );
        await first.moveTo(center - const Offset(20, 0));
        await second.moveTo(center + const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          transform.value.getMaxScaleOnAxis(),
          lessThan(fitted.getMaxScaleOnAxis()),
        );
        await second.up();
        await first.moveBy(const Offset(-120, 0));
        await first.up();
        await tester.pumpAndSettle();
        expect(find.text('2 / 3'), findsOneWidget);
        expect(repository.sources, hasLength(1));

        await tester.drag(viewport, const Offset(-120, 0));
        await tester.pumpAndSettle();
        expect(find.text('3 / 3'), findsOneWidget);
        expect(transform.value, fitted);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'viewer ${size.width} supports zoom and original image navigation',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final bytes = await tester.runAsync(png);
        if (bytes == null) throw StateError('PNG missing');
        final repository = _Repository(
          OriginalImage(bytes: bytes, width: 24, height: 16),
        );
        final exporter = _ExportService();
        final sources = [
          Uri.parse('https://i0.hdslb.com/a.png'),
          Uri.parse('https://i0.hdslb.com/b.png'),
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              originalImageRepositoryProvider.overrideWithValue(repository),
              imageExportServiceProvider.overrideWithValue(exporter),
            ],
            child: InputTestApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showImageViewer(context, sources, 0),
                    child: const Text('查看'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('查看'));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.text('1 / 2'), findsOneWidget);
        expect(find.text('100%'), findsOneWidget);
        await tester.tap(findMaterialTooltip('保存预览图'));
        await tester.pumpAndSettle();
        expect(find.text('已保存到 Pictures/BiliSail/test.png'), findsOneWidget);
        await tester.tap(findMaterialTooltip('复制预览图'));
        await tester.pumpAndSettle();
        expect(find.text('图片已复制到剪贴板'), findsOneWidget);
        expect(exporter.saved, [bytes]);
        expect(exporter.copied, [bytes]);
        expect(repository.sources, hasLength(1));
        final viewer = find.byType(InteractiveViewer);
        final viewport = tester.getRect(viewer);
        await tester.tapAt(viewport.center);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        await tester.dragFrom(viewport.center, const Offset(40, 20));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        await tester.tap(findMaterialTooltip('适应窗口'));
        await tester.pumpAndSettle();
        await tester.tap(findMaterialTooltip('放大'));
        await tester.pump();
        expect(find.text('125%'), findsOneWidget);
        await tester.tap(findMaterialTooltip('缩小'));
        await tester.pump();
        expect(find.text('100%'), findsOneWidget);
        await tester.tap(findMaterialTooltip('下一张'));
        await tester.pumpAndSettle();
        expect(find.text('2 / 2'), findsOneWidget);
        expect(repository.sources, sources.map(preview));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(find.text('1 / 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tapAt(viewport.topLeft + const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        await tester.tap(find.text('查看'));
        await tester.pumpAndSettle();
        await tester.tapAt(Offset(4, size.height - 4));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        await tester.tap(find.text('查看'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
      },
    );
  }

  testWidgets('mouse double click restores fit from any manual zoom', (
    tester,
  ) async {
    final repository = await _swipeRepository(tester);
    await _openViewer(tester, repository, count: 1, index: 0);
    final viewer = find.byType(InteractiveViewer);
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    final fitted = transform.value.clone();
    final center = tester.getCenter(viewer);
    for (final action in ['缩小', '实际大小', '放大']) {
      await tester.tap(findMaterialTooltip(action));
      await tester.pumpAndSettle();
      expect(transform.value, isNot(fitted));
      await _startDoubleTap(tester, center, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(transform.value, fitted, reason: action);
    }
    await _startDoubleTap(tester, center, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(
      transform.value.getMaxScaleOnAxis(),
      greaterThan(fitted.getMaxScaleOnAxis()),
    );
  });

  testWidgets('reduced motion skips both double tap transitions', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _openViewer(tester, await _swipeRepository(tester));
    final viewer = find.byType(InteractiveViewer);
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    final fitted = transform.value.clone();
    final center = tester.getCenter(viewer);
    await _startDoubleTap(tester, center);
    expect(
      transform.value.getMaxScaleOnAxis(),
      closeTo(fitted.getMaxScaleOnAxis() * 2, .000001),
    );
    await _startDoubleTap(tester, center);
    expect(transform.value, fitted);
    await tester.pumpAndSettle();
  });

  testWidgets('manual input and changing pictures interrupt double tap zoom', (
    tester,
  ) async {
    await _openViewer(tester, await _swipeRepository(tester));
    final viewer = find.byType(InteractiveViewer);
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    final fitted = transform.value.clone();
    final center = tester.getCenter(viewer);
    await _startDoubleTap(tester, center);
    await tester.pump(const Duration(milliseconds: 100));
    final scale = transform.value.getMaxScaleOnAxis();
    await tester.drag(viewer, const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(transform.value.getMaxScaleOnAxis(), closeTo(scale, .000001));
    expect(find.text('2 / 3'), findsOneWidget);

    await _startDoubleTap(tester, center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(findMaterialTooltip('实际大小'));
    await tester.pumpAndSettle();
    expect(transform.value.getMaxScaleOnAxis(), 1);
    await tester.tap(findMaterialTooltip('适应窗口'));
    await tester.pumpAndSettle();
    await _startDoubleTap(tester, center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(findMaterialTooltip('下一张'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    expect(transform.value, fitted);
  });

  for (final phase in ['gesture', 'animation']) {
    testWidgets('double tap stays anchored if the original loads mid-$phase', (
      tester,
    ) async {
      final repository = _PendingRepository();
      await _openViewer(tester, repository, pending: true);
      final preview = (await _swipeRepository(tester)).image;
      repository.reads.single.result.complete(preview);
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看原图'));
      await tester.pump();
      final viewer = find.byType(InteractiveViewer);
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      final viewport = tester.getRect(viewer);
      final point = viewport.center + const Offset(60, -30);
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 80));
      final second = await tester.startGesture(point);
      final local = point - viewport.topLeft;
      final focus = transform.toScene(local);
      final fit = transform.value.getMaxScaleOnAxis();
      if (phase == 'animation') {
        await second.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(
          transform.value.getMaxScaleOnAxis(),
          inExclusiveRange(fit, fit * 2),
        );
      }
      final before = transform.value.getMaxScaleOnAxis();
      repository.reads.last.result.complete(
        OriginalImage(bytes: preview.bytes, width: 2400, height: 1600),
      );
      await tester.pump();
      await tester.pump();
      expect(find.bySemanticsLabel('原图 2'), findsOneWidget);
      // Double the image resolution without changing its on-screen geometry.
      expect(transform.value.getMaxScaleOnAxis(), closeTo(before / 2, .000001));
      expect(transform.toScene(local), offsetMoreOrLessEquals(focus * 2));
      if (phase == 'gesture') await second.up();
      await tester.pumpAndSettle();
      expect(transform.value.getMaxScaleOnAxis(), closeTo(fit, .000001));
      expect(transform.toScene(local), offsetMoreOrLessEquals(focus * 2));
    });
  }

  testWidgets('swiping during loading or failure cancels stale originals', (
    tester,
  ) async {
    final repository = _PendingRepository();
    await _openViewer(tester, repository, pending: true);
    final loading = find.text('正在加载预览图…');
    await tester.drag(loading, const Offset(-120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.text('3 / 3'), findsOneWidget);
    expect(repository.reads.first.cancellation.isCancelled, isTrue);
    final image = (await _swipeRepository(tester)).image;
    repository.reads.first.result.complete(image);
    await tester.pump();
    expect(loading, findsOneWidget);
    repository.reads[1].result.completeError(StateError('failed image'));
    await tester.pump();
    final failure = find.text('预览图无法读取，请重试');
    expect(failure, findsOneWidget);
    await tester.drag(failure, const Offset(120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.text('2 / 3'), findsOneWidget);
    repository.reads[2].result.complete(image);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(loading, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'one page ahead is decoded before dragging and reused on the first frame after reopening',
    (tester) async {
      final repository = _AutomaticRepository();
      final cache = AppImageCache(
        ImageByteCache(
          directory: () async => throw StateError('no disk access'),
        ),
      );
      final sources = List.generate(
        4,
        (i) => Uri.https('i0.hdslb.com', '/$i.jpg'),
      );
      final images = [
        for (var i = 0; i < 2; i++) (await _swipeRepository(tester)).image,
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            originalImageRepositoryProvider.overrideWithValue(repository),
          ],
          child: AppImageCacheScope(
            cache: cache,
            child: InputTestApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => showImageViewer(context, sources, 1),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repository.autoReads.single.source, sources[1]);
      repository.autoReads.first.result.complete(images.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(repository.autoReads.map((r) => r.source), [
        sources[1],
        sources[2],
      ]);
      repository.autoReads.last.result.complete(images.last);
      await tester.pump();
      for (final image in images) {
        final provider = viewerImageProvider(image);
        for (var i = 0; i < 40; i++) {
          final status = await provider.obtainCacheStatus(
            configuration: ImageConfiguration.empty,
          );
          if (status?.keepAlive == true) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(
          (await provider.obtainCacheStatus(
            configuration: ImageConfiguration.empty,
          ))?.keepAlive,
          isTrue,
        );
      }
      Finder picture(int page) => find.byWidgetPredicate(
        (widget) => widget is Image && widget.semanticLabel == '原图 $page',
      );
      ui.Image? frame(int page) => tester
          .widget<RawImage>(
            find.descendant(of: picture(page), matching: find.byType(RawImage)),
          )
          .image;
      final viewport = find.byType(InteractiveViewer);
      final drag = await tester.startGesture(tester.getCenter(viewport));
      await drag.moveBy(const Offset(-230, 0));
      await tester.pump();
      expect(frame(3), isNotNull);
      expect(find.text('2 / 4'), findsOneWidget);
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(frame(3), isNotNull);
      expect(find.text('3 / 4'), findsOneWidget);
      expect(repository.autoReads, hasLength(2));
      await tester.tap(findMaterialTooltip('关闭图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开'));
      await tester.pump();
      expect(frame(2), isNotNull);
      expect(
        tester.getCenter(picture(2)).dx,
        closeTo(tester.getCenter(viewport).dx, 1),
      );
      expect(find.textContaining('正在加载'), findsNothing);
      await tester.pumpAndSettle();
      expect(repository.autoReads, hasLength(2));
      expect(repository.sources, isEmpty);
      await tester.tap(findMaterialTooltip('关闭图片'));
      await tester.pumpAndSettle();
      cache.enabled = false;
      expect(cache.viewerImages, isNull);
      expect(
        (await viewerImageProvider(images.first)
                .obtainCacheStatus(configuration: ImageConfiguration.empty))
            ?.keepAlive,
        isFalse,
      );
      await tester.tap(find.text('打开'));
      await tester.pump();
      expect(repository.autoReads, hasLength(3));
      await tester.pumpWidget(const SizedBox());
      expect(repository.autoReads.last.cancellation.isCancelled, isTrue);
      await cache.close();
    },
  );

  testWidgets(
    'a pending drag upgrades in place before release and keeps its decoded frame',
    (tester) async {
      final thumbnail = (await _swipeRepository(tester)).image;
      final full = (await _swipeRepository(tester)).image;
      final repository = _AutomaticRepository();
      final sources = List.generate(
        2,
        (i) => Uri.https('i0.hdslb.com', '/$i.png'),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            originalImageRepositoryProvider.overrideWithValue(repository),
          ],
          child: InputTestApp(
            home: ImageViewer(
              request: ImageViewerRequest(
                sources,
                0,
                findPreview: (_) => (image: thumbnail, isOriginal: false),
              ),
            ),
          ),
        ),
      );
      final viewport = find.byType(InteractiveViewer);
      final drag = await tester.startGesture(tester.getCenter(viewport));
      await drag.moveBy(const Offset(-200, 0));
      await tester.pump();
      expect(repository.autoReads.map((r) => r.source), sources);
      repository.autoReads.last.result.complete(full);
      await tester.idle();
      await tester.pump();
      final original = find.byWidgetPredicate(
        (widget) => widget is Image && widget.semanticLabel == '原图 2',
      );
      expect(original, findsOneWidget);
      expect(find.text('1 / 2'), findsOneWidget);
      final raw = find.descendant(
        of: original,
        matching: find.byType(RawImage),
      );
      for (
        var i = 0;
        i < 40 && tester.widget<RawImage>(raw).image == null;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      expect(repository.autoReads, hasLength(2));
      expect(repository.autoReads.first.cancellation.isCancelled, isTrue);
    },
  );

  testWidgets(
    'a tile fits the viewport and the original keeps the zoom and focal point',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = _AutomaticRepository();
      final tile = OriginalImage(
        bytes: (await _swipeRepository(tester)).image.bytes,
        width: 180,
        height: 120,
      );
      final full = (await _swipeRepository(tester)).image;
      final request = ImageViewerRequest(
        [Uri.https('i0.hdslb.com', '/picture.jpg')],
        0,
        findPreview: (_) => (image: tile, isOriginal: false),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            originalImageRepositoryProvider.overrideWithValue(repository),
            imageExportServiceProvider.overrideWithValue(_ExportService()),
          ],
          child: InputTestApp(home: ImageViewer(request: request)),
        ),
      );
      await tester.pump();
      final viewer = find.byType(InteractiveViewer);
      final transform = tester
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      final viewport = tester.getRect(viewer);
      expect(
        tile.width * transform.value.getMaxScaleOnAxis(),
        closeTo(viewport.width, .01),
      );
      await tester.tap(findMaterialTooltip('放大'));
      await tester.pump();
      await tester.drag(viewer, const Offset(-22, -30));
      await tester.pump();
      final before = transform.value.clone();
      repository.autoReads.single.result.complete(full);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('原图 1'), findsOneWidget);
      expect(tester.getRect(viewer), viewport);
      expect(
        transform.value.getMaxScaleOnAxis() * full.width,
        closeTo(before.getMaxScaleOnAxis() * tile.width, .01),
      );
      expect(transform.value.storage[12], closeTo(before.storage[12], .01));
      expect(transform.value.storage[13], closeTo(before.storage[13], .01));
    },
  );

  testWidgets('cached pictures stay visible while automatic originals load', (
    tester,
  ) async {
    final bytes = await tester.runAsync(png);
    if (bytes == null) throw StateError('PNG missing');
    final first = OriginalImage(bytes: bytes, width: 420, height: 240);
    final second = OriginalImage(
      bytes: Uint8List.fromList(bytes),
      width: 180,
      height: 280,
    );
    final repository = _AutomaticRepository();
    final sources = List.generate(
      2,
      (i) => Uri.https('i0.hdslb.com', '/$i.png'),
    );
    final request = ImageViewerRequest(
      sources,
      0,
      findPreview: (source) =>
          (image: source == sources[0] ? first : second, isOriginal: false),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          originalImageRepositoryProvider.overrideWithValue(repository),
        ],
        child: InputTestApp(home: ImageViewer(request: request)),
      ),
    );
    await tester.pump();
    expect(repository.autoReads.single.source, sources.first);
    expect(find.bySemanticsLabel('预览图 1'), findsOneWidget);
    expect(find.text('正在加载原图…'), findsOneWidget);
    final viewport = find.byType(InteractiveViewer);
    final viewportCenter = tester.getCenter(viewport);
    final drag = await tester.startGesture(viewportCenter);
    await drag.moveBy(Offset(-tester.getSize(viewport).width * .7, 0));
    await tester.pump();
    final adjacent = find.byWidgetPredicate(
      (widget) => widget is Image && widget.semanticLabel == '预览图 2',
    );
    final adjacentFrame = find.descendant(
      of: adjacent,
      matching: find.byType(RawImage),
    );
    for (var attempt = 0; attempt < 30; attempt++) {
      if (tester.widget<RawImage>(adjacentFrame).image != null) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(tester.widget<RawImage>(adjacentFrame).image, isNotNull);
    expect(tester.getCenter(adjacent).dx, greaterThan(viewportCenter.dx));
    expect(find.text('1 / 2'), findsOneWidget);
    expect(repository.sources, isEmpty);

    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(tester.getCenter(adjacent).dx, closeTo(viewportCenter.dx, 1));
    expect(tester.widget<RawImage>(adjacentFrame).image, isNotNull);
    expect(repository.sources, isEmpty);
    expect(repository.autoReads.first.cancellation.isCancelled, isTrue);
    expect(repository.autoReads.last.source, sources.last);
    repository.autoReads.first.result.complete(first);
    await tester.pump();
    expect(find.bySemanticsLabel('预览图 2'), findsOneWidget);
    final original = (await _swipeRepository(tester)).image;
    repository.autoReads.last.result.complete(original);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('原图 2'), findsOneWidget);
    expect(find.text('查看原图'), findsNothing);

    await tester.drag(viewport, const Offset(120, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.bySemanticsLabel('预览图 1'), findsOneWidget);
    expect(repository.autoReads.map((read) => read.source), [
      sources.first,
      sources.last,
      sources.first,
    ]);
    repository.autoReads.last.result.complete(first);
    await tester.pumpAndSettle();

    final revisit = await tester.startGesture(tester.getCenter(viewport));
    await revisit.moveBy(const Offset(-120, 0));
    await tester.pump();
    final cachedOriginal = find.byWidgetPredicate(
      (widget) => widget is Image && widget.semanticLabel == '原图 2',
    );
    expect(cachedOriginal, findsOneWidget);
    expect(tester.widget<Image>(cachedOriginal).width, original.width);
    await revisit.up();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('原图 2'), findsOneWidget);
    expect(find.text('正在加载原图…'), findsNothing);
    expect(repository.autoReads, hasLength(3));
    expect(repository.sources, isEmpty);
  });

  testWidgets(
    'when automatic original is deferred, load preview and offer manual original',
    (tester) async {
      final repository = _AutomaticRepository();
      final sources = await _openViewer(
        tester,
        repository,
        pending: true,
        count: 1,
        index: 0,
      );
      expect(repository.autoReads.single.source, sources.single);
      expect(repository.sources, isEmpty);
      repository.autoReads.single.result.complete(null);
      await tester.pump();
      expect(repository.sources, [preview(sources.single)]);
      final image = (await _swipeRepository(tester)).image;
      repository.reads.single.result.complete(image);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('预览图 1'), findsOneWidget);
      await tester.tap(find.text('查看原图'));
      await tester.pump();
      expect(repository.sources, [preview(sources.single), sources.single]);
      repository.reads.last.result.complete(image);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('原图 1'), findsOneWidget);
    },
  );

  testWidgets('a source without a preview can still be selected manually', (
    tester,
  ) async {
    final repository = _AutomaticRepository();
    final source = Uri.https('message.biliimg.com', '/photo.jpg');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          originalImageRepositoryProvider.overrideWithValue(repository),
        ],
        child: InputTestApp(
          home: ImageViewer(request: ImageViewerRequest([source], 0)),
        ),
      ),
    );
    expect(repository.autoReads.single.source, source);
    repository.autoReads.single.result.complete(null);
    await tester.pumpAndSettle();
    expect(repository.sources, isEmpty);
    expect(find.text('原图大小未知或超过自动加载上限，请手动查看'), findsOneWidget);
    await tester.tap(find.text('查看原图'));
    await tester.pump();
    expect(repository.sources, [source]);
    repository.reads.single.result.complete(
      (await _swipeRepository(tester)).image,
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('原图 1'), findsOneWidget);
  });

  testWidgets(
    'an 18-picture gallery opens at the tapped index and pages to the end',
    (tester) async {
      final repository = await _swipeRepository(tester);
      final sources = await _openViewer(
        tester,
        repository,
        count: 18,
        index: 16,
      );
      expect(find.text('17 / 18'), findsOneWidget);
      expect(repository.sources, [preview(sources[16])]);

      await tester.drag(find.byType(InteractiveViewer), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(find.text('18 / 18'), findsOneWidget);
      expect(repository.sources, [preview(sources[16]), preview(sources.last)]);
    },
  );

  testWidgets('a single original remains pannable without image paging', (
    tester,
  ) async {
    final repository = await _swipeRepository(tester);
    await _openViewer(tester, repository, count: 1, index: 0);
    final viewport = find.byType(InteractiveViewer);
    final transform = tester
        .widget<InteractiveViewer>(viewport)
        .transformationController!;
    final initial = transform.value.clone();
    await tester.drag(viewport, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(
      transform.value.getTranslation().x,
      lessThan(initial.getTranslation().x),
    );
    expect(find.text('1 / 1'), findsOneWidget);
    expect(repository.sources, hasLength(1));
  });
}

Future<void> _startDoubleTap(
  WidgetTester tester,
  Offset point, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
}) async {
  await tester.tapAt(point, kind: kind);
  await tester.pump(const Duration(milliseconds: 80));
  await tester.tapAt(point, kind: kind);
  await tester.pump();
}

Future<_Repository> _swipeRepository(WidgetTester tester) async {
  final bytes = await tester.runAsync(png);
  if (bytes == null) throw StateError('PNG missing');
  return _Repository(OriginalImage(bytes: bytes, width: 1200, height: 800));
}

Future<List<Uri>> _openViewer(
  WidgetTester tester,
  OriginalImageRepository repository, {
  int count = 3,
  int index = 1,
  bool pending = false,
  ImageExportService? exporter,
}) async {
  final sources = List.generate(
    count,
    (index) => Uri.https('i0.hdslb.com', '/$index.png'),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        originalImageRepositoryProvider.overrideWithValue(repository),
        if (exporter != null)
          imageExportServiceProvider.overrideWithValue(exporter),
      ],
      child: InputTestApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showImageViewer(context, sources, index),
              child: const Text('查看'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('查看'));
  if (pending) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  } else {
    await tester.pumpAndSettle();
  }
  return sources;
}

class _PendingRepository implements OriginalImageRepository {
  final sources = <Uri>[];
  final reads =
      <({RequestCancellation cancellation, Completer<OriginalImage> result})>[];

  @override
  Future<OriginalImage> load(Uri source, RequestCancellation cancellation) {
    sources.add(source);
    final result = Completer<OriginalImage>();
    reads.add((cancellation: cancellation, result: result));
    return result.future;
  }
}

class _AutomaticRepository extends _PendingRepository
    implements AutomaticOriginalImageRepository {
  final autoReads =
      <
        ({
          Uri source,
          RequestCancellation cancellation,
          Completer<OriginalImage?> result,
        })
      >[];

  @override
  Future<OriginalImage?> loadAutomatically(
    Uri source,
    RequestCancellation cancellation,
  ) {
    final result = Completer<OriginalImage?>();
    autoReads.add((source: source, cancellation: cancellation, result: result));
    return result.future;
  }
}

class _ExportService implements ImageExportService {
  final saved = <Uint8List>[];
  final copied = <Uint8List>[];
  @override
  bool get supported => true;
  @override
  Future<String> save(Uint8List data) async {
    saved.add(data);
    return 'Pictures/BiliSail/test.png';
  }

  @override
  Future<void> copy(Uint8List data) async {
    copied.add(data);
  }
}

class _Repository implements OriginalImageRepository {
  _Repository(this.image);
  final OriginalImage image;
  final sources = <Uri>[];
  @override
  Future<OriginalImage> load(
    Uri source,
    RequestCancellation cancellation,
  ) async {
    sources.add(source);
    return image;
  }
}
