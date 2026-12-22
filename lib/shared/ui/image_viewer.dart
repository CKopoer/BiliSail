import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/input/input_stroke.dart';
import '../../core/input/shortcut_dispatcher.dart';
import '../../core/presentation/app_image_provider.dart';
import '../../core/presentation/input_scope.dart';
import '../../core/presentation/motion_preferences.dart';
import '../../core/presentation/television_scope.dart';
import '../../domain/shortcut_command.dart';

import '../../features/image_viewer/application/image_viewer_controller.dart';
import '../../features/image_viewer/domain/original_image.dart';
import 'app_network_image.dart';

Future<void> showImageViewer(
  BuildContext context,
  List<Uri> images,
  int index, {
  bool privateMedia = false,
}) {
  if (images.isEmpty) return Future.value();
  final navigator = Navigator.of(context);
  // Private messages can use the same CDN host as public posts.
  final cache = privateMedia ? null : AppImageCacheScope.maybeOf(context);
  final generation = cache?.bytes.generation;
  // The request identifies the controller for this preview. Route rebuilds
  // must keep it stable because the viewer starts loading only in initState.
  final request = ImageViewerRequest(
    images,
    index,
    cache: cache?.viewerImages,
    findPreview: cache == null
        ? null
        : (source) {
            if (cache.bytes.generation != generation) return null;
            final preview = cache.previewFor(source);
            if (preview == null ||
                !OriginalImage.acceptsDimensions(
                  preview.width,
                  preview.height,
                )) {
              return null;
            }
            return (
              image: OriginalImage(
                bytes: preview.bytes,
                width: preview.width,
                height: preview.height,
              ),
              isOriginal: preview.isOriginal,
            );
          },
  );
  // showDialog creates a native window when desktop windowing is enabled in
  // the pinned SDK. Keep the shared viewer on its owning window's Navigator.
  return navigator.push<void>(
    DialogRoute<void>(
      context: context,
      builder: (_) => ImageViewer(request: request),
      // The viewer paints its background edge to edge and protects controls
      // with its own safe area. A route-level inset would expose the barrier.
      useSafeArea: false,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierColor:
          DialogTheme.of(context).barrierColor ??
          Theme.of(context).dialogTheme.barrierColor ??
          Colors.black54,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    ),
  );
}

class ImageViewer extends ConsumerStatefulWidget {
  const ImageViewer({super.key, required this.request});
  final ImageViewerRequest request;
  @override
  ConsumerState<ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends ConsumerState<ImageViewer>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final _transform = TransformationController();
  final _focus = FocusNode();
  late final AnimationController _slideOffset;
  late final AnimationController _zoomAnimation;
  final _zoomTween = Matrix4Tween();
  bool _panning = false;
  bool _showingTile = false;
  OriginalImage? _shown;
  int? _shownIndex;
  Timer? _prefetchTimer;
  int _direction = 1;
  Size _viewport = Size.zero;
  late Offset _pointerDownPosition;
  final _pointers = <int>{};
  ({int pointer, int index, Offset position})? _swipeStart;
  ({int index, ImageViewerPreview? preview})? _neighbor;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _slideOffset = AnimationController.unbounded(vsync: this);
    _zoomAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_applyZoomFrame);
    final initial = ref.read(imageViewerControllerProvider(widget.request));
    _shown = initial.image;
    _shownIndex = initial.index;
    _showingTile = initial.loading && initial.image != null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The toolbar can subscribe once the first layout has determined fit.
      setState(() {});
      if (initial.loading) {
        ref.read(imageViewerControllerProvider(widget.request).notifier).load();
      } else {
        _scheduleAdjacent(initial);
      }
    });
  }

  bool _keepFrame(OriginalImage image) =>
      viewerFrameCost(image) > 0 &&
      widget.request.cache?.contains(image) == true;

  void _evict(OriginalImage? image) {
    if (image == null) return;
    if (!_keepFrame(image)) viewerImageProvider(image).evict();
    viewerImageProvider(image, background: true).evict();
  }

  void _scheduleAdjacent(ImageViewerState page) {
    _prefetchTimer?.cancel();
    final count = widget.request.images.length;
    if (page.loading ||
        page.image == null ||
        count < 2 ||
        widget.request.cache?.isClosed != false) {
      return;
    }
    final next = page.index + _direction;
    final target = next < 0 || next >= count ? page.index - _direction : next;
    // Brief visits during a rapid sequence of key presses should not cause a
    // chain of unused downloads. A real drag skips this delay.
    _prefetchTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted &&
          _neighbor == null &&
          ModalRoute.isCurrentOf(context) != false &&
          widget.request.cache?.isClosed == false) {
        unawaited(_prepareAdjacent(target));
      }
    });
  }

  Future<void> _prepareAdjacent(int index) async {
    final controller = ref.read(
      imageViewerControllerProvider(widget.request).notifier,
    );
    final image = await controller.prepareAdjacent(index);
    if (!mounted || image == null) return;
    if (_neighbor?.index == index) {
      if (identical(_neighbor?.preview?.image, image)) return;
      _evict(_neighbor?.preview?.image);
      setState(() {
        _neighbor = (index: index, preview: controller.cachedPreview(index));
      });
    } else if (_keepFrame(image)) {
      await precacheImage(
        viewerImageProvider(image),
        context,
        onError: (_, _) {},
      );
    }
  }

  @override
  void didHaveMemoryPressure() {
    _prefetchTimer?.cancel();
    ref
        .read(imageViewerControllerProvider(widget.request).notifier)
        .trimInactiveImages();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefetchTimer?.cancel();
    _evict(_shown);
    _evict(_neighbor?.preview?.image);
    _slideOffset.dispose();
    _zoomAnimation.dispose();
    _transform.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _applyZoomFrame() {
    final progress = Curves.easeInOutCubic.transform(_zoomAnimation.value);
    _transform.value = _zoomTween.transform(progress);
  }

  void _scale(double scale, {Offset? focalPoint, bool animate = false}) {
    _zoomAnimation.stop();
    final image = _shown;
    if (image == null || _viewport.isEmpty) return;
    final clamped = scale.clamp(.0001, 8.0);
    final offset = focalPoint == null
        ? Offset(
            (_viewport.width - image.width * clamped) / 2,
            (_viewport.height - image.height * clamped) / 2,
          )
        : focalPoint - _transform.toScene(focalPoint) * clamped;
    final target = Matrix4.identity()
      ..translateByDouble(offset.dx, offset.dy, 0, 1)
      // InteractiveViewer reads the maximum scale across all three axes.
      ..scaleByDouble(clamped, clamped, clamped, 1);
    if (!animate || shouldReduceMotion(context)) {
      _transform.value = target;
      return;
    }
    _zoomTween
      ..begin = _transform.value
      ..end = target;
    _zoomAnimation.forward(from: 0);
  }

  double get _fitScale {
    final image = _shown;
    if (image == null || _viewport.isEmpty) return 1;
    final width = _viewport.width / image.width;
    final height = _viewport.height / image.height;
    return (width < height ? width : height).clamp(.0001, _showingTile ? 8 : 1);
  }

  void _fit() => _scale(_fitScale);

  void _toggleZoom() {
    if (_slideOffset.isAnimating) return;
    final fit = _fitScale;
    final scale = _transform.value.getMaxScaleOnAxis();
    final zoomIn = (scale - fit).abs() <= precisionErrorTolerance;
    _scale(
      zoomIn ? fit * 2 : fit,
      focalPoint: zoomIn ? _pointerDownPosition : null,
      animate: true,
    );
  }

  bool get _canSwipe =>
      widget.request.images.length > 1 &&
      (_shown == null ||
          _transform.value.getMaxScaleOnAxis() <= _fitScale * 1.001);

  void _onPointerDown(PointerDownEvent event) {
    // Keep the double-tap anchor in viewport coordinates. The original may
    // replace a lower-resolution preview between the second down and up.
    _pointerDownPosition = event.localPosition;
    _pointers.add(event.pointer);
    // Observe the same pointers as InteractiveViewer without competing with
    // its scale recognizer. A second finger cancels paging until all lift.
    if (_pointers.length > 1) {
      _swipeStart = null;
      if (_neighbor != null) unawaited(_settleSwipe(commit: false));
    } else if (event.buttons == kPrimaryButton &&
        _canSwipe &&
        !_slideOffset.isAnimating) {
      _swipeStart = (
        pointer: event.pointer,
        index: ref.read(imageViewerControllerProvider(widget.request)).index,
        position: _pointerDownPosition,
      );
    }
  }

  void _updateSwipe(PointerMoveEvent event) {
    final start = _swipeStart;
    if (start == null || start.pointer != event.pointer || !_canSwipe) return;
    final delta = event.localPosition - start.position;
    if (_neighbor == null &&
        (delta.dx.abs() < kTouchSlop ||
            delta.dx.abs() <= delta.dy.abs() * 1.5)) {
      return;
    }
    final next = start.index + (delta.dx < 0 ? 1 : -1);
    if (next < 0 || next >= widget.request.images.length || delta.dx == 0) {
      _slideOffset.value = 0;
      return;
    }
    if (_neighbor?.index != next) {
      _prefetchTimer?.cancel();
      _evict(_neighbor?.preview?.image);
      final controller = ref.read(
        imageViewerControllerProvider(widget.request).notifier,
      );
      setState(() {
        _neighbor = (index: next, preview: controller.cachedPreview(next));
      });
      unawaited(_prepareAdjacent(next));
    }
    _slideOffset.value = delta.dx.clamp(-_viewport.width, _viewport.width);
  }

  void _endSwipe(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    final start = _swipeStart;
    if (start == null || start.pointer != event.pointer) return;
    _swipeStart = null;
    final delta = event.localPosition - start.position;
    final threshold = (_viewport.width * .15).clamp(48.0, 100.0);
    final commit =
        _canSwipe &&
        _neighbor?.index == start.index + (delta.dx < 0 ? 1 : -1) &&
        delta.dx.abs() >= threshold &&
        delta.dx.abs() > delta.dy.abs() * 1.5;
    unawaited(_settleSwipe(commit: commit));
  }

  void _cancelSwipe(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    if (_swipeStart?.pointer != event.pointer) return;
    _swipeStart = null;
    unawaited(_settleSwipe(commit: false));
  }

  Future<void> _settleSwipe({required bool commit}) async {
    final neighbor = _neighbor;
    if (neighbor == null) return;
    final target = commit ? _slideOffset.value.sign * _viewport.width : 0.0;
    try {
      await _slideOffset
          .animateTo(
            target,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          )
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    final selected = commit && _canSwipe;
    _resetSwipe(evictNeighbor: !selected);
    if (selected) {
      unawaited(
        ref
            .read(imageViewerControllerProvider(widget.request).notifier)
            .load(neighbor.index),
      );
      if (!identical(_shown?.bytes, neighbor.preview?.image.bytes)) {
        _evict(neighbor.preview?.image);
      }
    }
  }

  void _resetSwipe({bool evictNeighbor = true}) {
    _swipeStart = null;
    _slideOffset.value = 0;
    if (evictNeighbor && _neighbor != null) {
      ref
          .read(imageViewerControllerProvider(widget.request).notifier)
          .cancelAdjacent();
      _evict(_neighbor?.preview?.image);
    }
    if (_neighbor != null) setState(() => _neighbor = null);
  }

  void _zoom(double factor) {
    _resetSwipe();
    _scale(_transform.value.getMaxScaleOnAxis() * factor);
  }

  void _panImage(double dx, double dy) {
    _zoomAnimation.stop();
    final image = _shown;
    if (image == null || _viewport.isEmpty) return;
    final matrix = _transform.value.clone();
    final scale = matrix.getMaxScaleOnAxis();
    double axis(
      double viewport,
      double length,
      double value,
      double direction,
    ) {
      final margin = viewport - length * scale;
      if (margin >= 0) return margin / 2;
      return (value - direction * viewport * .65).clamp(margin, 0);
    }

    matrix.setTranslationRaw(
      axis(_viewport.width, image.width.toDouble(), matrix.storage[12], dx),
      axis(_viewport.height, image.height.toDouble(), matrix.storage[13], dy),
      0,
    );
    _transform.value = matrix;
  }

  KeyEventResult _pictureKey(FocusNode node, KeyEvent event) {
    if (!_panning) return KeyEventResult.ignored;
    final movement = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => const Offset(0, -1),
      LogicalKeyboardKey.arrowDown => const Offset(0, 1),
      LogicalKeyboardKey.arrowLeft => const Offset(-1, 0),
      LogicalKeyboardKey.arrowRight => const Offset(1, 0),
      _ => null,
    };
    if (movement == null) return KeyEventResult.ignored;
    if (event is! KeyUpEvent && !event.synthesized) {
      _panImage(movement.dx, movement.dy);
    }
    return KeyEventResult.handled;
  }

  void _move(int delta) {
    _resetSwipe();
    final provider = imageViewerControllerProvider(widget.request);
    ref.read(provider.notifier).load(ref.read(provider).index + delta);
  }

  CommandOutcome _command(ReservedShortcut command, InputStroke stroke) {
    if (stroke.phase == InputPhase.up) return CommandOutcome.noOp;
    switch (command) {
      case ReservedShortcut.imageClose:
        if (_panning) {
          setState(() => _panning = false);
        } else {
          Navigator.pop(context);
        }
      case ReservedShortcut.imagePrevious:
        if (_panning) {
          _panImage(-1, 0);
        } else {
          _move(-1);
        }
      case ReservedShortcut.imageNext:
        if (_panning) {
          _panImage(1, 0);
        } else {
          _move(1);
        }
      case ReservedShortcut.imageZoomIn:
        _zoom(1.25);
      case ReservedShortcut.imageZoomOut:
        _zoom(.8);
    }
    return CommandOutcome.completed;
  }

  Widget _button(String tooltip, IconData icon, VoidCallback? action) =>
      IconButton(
        tooltip: tooltip,
        onPressed: action,
        icon: Icon(icon, size: 20),
        color: Colors.white,
        disabledColor: Colors.white38,
      );

  Widget _group(List<Widget> children) => GestureDetector(
    excludeFromSemantics: true,
    onTap: () {},
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xdd202020),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );

  Widget _buildViewport(ImageViewerState state) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _onPointerDown,
    onPointerMove: _updateSwipe,
    onPointerUp: _endSwipe,
    onPointerCancel: _cancelSwipe,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (_viewport != size) {
          final initial = _viewport.isEmpty;
          final widthChanged = _viewport.width != size.width;
          final wasFitted =
              _transform.value.getMaxScaleOnAxis() <= _fitScale * 1.001;
          _viewport = size;
          if (initial && _shown != null) _fit();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (widthChanged) _resetSwipe();
            if (widthChanged || wasFitted) _fit();
          });
        }
        final current = _buildCurrentPage(state);
        final neighbor = _neighbor;
        final adjacent = neighbor == null
            ? null
            : _buildAdjacentPage(neighbor.index, neighbor.preview);
        final displacement =
            ((neighbor?.index ?? state.index) - state.index) * size.width;
        return ClipRect(
          child: ValueListenableBuilder<double>(
            valueListenable: _slideOffset,
            // Keep the main image mounted throughout the drag and settle.
            child: current,
            builder: (_, offset, child) => Stack(
              fit: StackFit.expand,
              children: [
                Transform.translate(offset: Offset(offset, 0), child: child),
                if (adjacent != null)
                  IgnorePointer(
                    child: ExcludeSemantics(
                      child: Transform.translate(
                        offset: Offset(displacement + offset, 0),
                        child: adjacent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _loadingPage(bool original) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(original ? '正在加载原图…' : '正在加载预览图…'),
      ],
    ),
  );

  Widget _buildAdjacentPage(int index, ImageViewerPreview? preview) {
    if (preview == null) {
      return _loadingPage(
        widget.request.previewSource(index) == widget.request.images[index],
      );
    }
    return Center(
      child: FittedBox(
        fit: preview.isOriginal ? BoxFit.scaleDown : BoxFit.contain,
        child: _buildPicture(
          preview.image,
          index: index,
          isOriginal: preview.isOriginal,
        ),
      ),
    );
  }

  Widget _buildCurrentPage(ImageViewerState state) {
    final image = state.image;
    if (image == null) {
      if (state.loading) return _loadingPage(state.originalRequested);
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(state.message ?? '图片加载失败'),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => ref
                  .read(imageViewerControllerProvider(widget.request).notifier)
                  .retry(),
              child: Text(state.originalRequested ? '查看原图' : '重试'),
            ),
          ],
        ),
      );
    }
    return Listener(
      onPointerSignal: (event) {
        if (event is PointerScrollEvent &&
            InputModifierScope.anyPressedOf(context, const [
              LogicalKeyboardKey.controlLeft,
              LogicalKeyboardKey.controlRight,
            ])) {
          GestureBinding.instance.pointerSignalResolver.register(
            event,
            (_) => _zoom(event.scrollDelta.dy < 0 ? 1.25 : .8),
          );
        }
      },
      child: ValueListenableBuilder<Matrix4>(
        valueListenable: _transform,
        // Toolbar hover and tooltip animations must not repaint the image.
        builder: (_, _, child) => RepaintBoundary(
          child: InteractiveViewer(
            transformationController: _transform,
            onInteractionStart: (_) => _zoomAnimation.stop(),
            panEnabled: !_canSwipe,
            constrained: false,
            minScale: .0001,
            maxScale: 8,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            child: child!,
          ),
        ),
        // The hit area follows the image, leaving the surrounding viewport
        // available for dismissal.
        child: GestureDetector(
          key: ValueKey(state.index),
          excludeFromSemantics: true,
          onTap: () {},
          onDoubleTap: _toggleZoom,
          child: _buildPicture(
            image,
            index: state.index,
            isOriginal: state.isOriginal,
          ),
        ),
      ),
    );
  }

  Widget _buildPicture(
    OriginalImage image, {
    required int index,
    required bool isOriginal,
  }) => Image(
    key: ValueKey(index),
    image: viewerImageProvider(image),
    width: image.width.toDouble(),
    height: image.height.toDouble(),
    fit: BoxFit.fill,
    gaplessPlayback: true,
    semanticLabel: '${isOriginal ? '原图' : '预览图'} ${index + 1}',
    errorBuilder: (_, _, _) => const Center(child: Text('图片解码失败')),
  );

  @override
  Widget build(BuildContext context) {
    final provider = imageViewerControllerProvider(widget.request);
    final state = ref.watch(provider);
    ref.listen(provider, (previous, next) {
      if (previous != null && previous.index != next.index) {
        _direction = (next.index - previous.index).sign;
      }
      if (previous?.index != next.index ||
          previous?.loading != next.loading ||
          previous?.image != next.image) {
        _scheduleAdjacent(next);
      }
      if (identical(next.image, _shown) && next.index == _shownIndex) return;
      final old = _shown;
      final image = next.image;
      final oldFit = _fitScale;
      final upgrading =
          old != null && next.index == _shownIndex && image != null;
      final zoom = _transform.value.getMaxScaleOnAxis() / oldFit;
      if (!identical(old?.bytes, image?.bytes)) _evict(old);
      if (!upgrading) _panning = false;
      _shown = next.image;
      _showingTile = next.loading && image != null;
      _shownIndex = next.index;
      if (upgrading && (zoom > 1.001 || _zoomAnimation.isAnimating)) {
        // Preserve the point under the viewport center during a resolution
        // change, including both ends of an in-flight double tap.
        final center = _viewport.center(Offset.zero);
        Matrix4 remap(Matrix4 matrix) {
          final scale = matrix.getMaxScaleOnAxis();
          final x = (center.dx - matrix.storage[12]) / (old.width * scale);
          final y = (center.dy - matrix.storage[13]) / (old.height * scale);
          final target = (scale / oldFit * _fitScale).clamp(.0001, 8.0);
          return Matrix4.identity()
            ..translateByDouble(
              center.dx - x * image.width * target,
              center.dy - y * image.height * target,
              0,
              1,
            )
            ..scaleByDouble(target, target, target, 1);
        }

        if (_zoomAnimation.isAnimating) {
          _zoomTween
            ..begin = remap(_zoomTween.transform(0))
            ..end = remap(_zoomTween.transform(1));
          _applyZoomFrame();
        } else {
          _transform.value = remap(_transform.value);
        }
      } else {
        _fit();
      }
    });
    ref.listen(imageViewerSessionProvider, (previous, next) {
      if (previous != next) _resetSwipe();
    });
    final canExport = ref.watch(imageExportServiceProvider).supported;
    final tv = TelevisionScope.active(context);
    final safePadding = MediaQuery.paddingOf(context);
    final image = state.image;
    final loadingOriginal = state.loading && state.originalRequested;
    final canRequestOriginal =
        !state.isOriginal &&
        !loadingOriginal &&
        (image != null || !state.originalRequested) &&
        widget.request.previewSource(state.index) !=
            widget.request.images[state.index];
    return CommandTargetScope<Object>(
      scope: CommandScope.local,
      commands: {
        for (final command in [
          ReservedShortcut.imageClose,
          ReservedShortcut.imagePrevious,
          ReservedShortcut.imageNext,
          ReservedShortcut.imageZoomIn,
          ReservedShortcut.imageZoomOut,
        ])
          command: (stroke) => _command(command, stroke),
      },
      child: PopScope<void>(
        canPop: !_panning,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _panning) setState(() => _panning = false);
        },
        child: Dialog.fullscreen(
          child: Focus(
            autofocus: !tv,
            focusNode: _focus,
            onKeyEvent: tv ? _pictureKey : null,

            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: () => Navigator.pop(context),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ColoredBox(
                      color: Theme.of(context).colorScheme.surface,
                    ),
                  ),
                  if (image != null &&
                      !(TelevisionScope.maybeOf(context)?.economy ?? false))
                    Positioned.fill(
                      child: Opacity(
                        opacity: .14,
                        child: ImageFiltered(
                          imageFilter: ui.ImageFilter.blur(
                            sigmaX: 28,
                            sigmaY: 28,
                          ),
                          child: Image(
                            image: viewerImageProvider(image, background: true),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: SafeArea(
                      child: Column(
                        children: [
                          const SizedBox(height: 48),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: _buildViewport(state),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    if (canRequestOriginal)
                                      _group([
                                        TextButton.icon(
                                          onPressed: () => ref
                                              .read(provider.notifier)
                                              .loadOriginal(),
                                          icon: const Icon(Icons.hd_outlined),
                                          label: const Text('查看原图'),
                                          style: TextButton.styleFrom(
                                            foregroundColor: Colors.white,
                                          ),
                                        ),
                                      ]),
                                    if (canExport)
                                      _group([
                                        _button(
                                          state.isOriginal ? '保存图片' : '保存预览图',
                                          Icons.save_alt,
                                          image == null || state.exporting
                                              ? null
                                              : () => ref
                                                    .read(
                                                      imageViewerControllerProvider(
                                                        widget.request,
                                                      ).notifier,
                                                    )
                                                    .export(save: true),
                                        ),
                                        _button(
                                          state.isOriginal ? '复制图片' : '复制预览图',
                                          Icons.copy_outlined,
                                          image == null || state.exporting
                                              ? null
                                              : () => ref
                                                    .read(
                                                      imageViewerControllerProvider(
                                                        widget.request,
                                                      ).notifier,
                                                    )
                                                    .export(save: false),
                                        ),
                                      ]),
                                    if (tv)
                                      _group([
                                        TextButton(
                                          onPressed: image == null
                                              ? null
                                              : () {
                                                  _scale(
                                                    _viewport.width /
                                                        image.width,
                                                  );
                                                  _panImage(
                                                    0,
                                                    -image.height.toDouble(),
                                                  );
                                                },
                                          style: TextButton.styleFrom(
                                            foregroundColor: Colors.white,
                                          ),
                                          child: const Text('适合宽度'),
                                        ),
                                        FilledButton(
                                          onPressed: image == null
                                              ? null
                                              : () => setState(
                                                  () => _panning = !_panning,
                                                ),
                                          child: Text(
                                            _panning ? '结束平移' : '平移图片',
                                          ),
                                        ),
                                      ]),
                                    _group([
                                      _button(
                                        '适应窗口',
                                        Icons.fit_screen,
                                        image == null ? null : _fit,
                                      ),
                                      _button(
                                        '实际大小',
                                        Icons.photo_size_select_actual_outlined,
                                        image == null ? null : () => _scale(1),
                                      ),
                                      _button(
                                        '缩小',
                                        Icons.remove_circle_outline,
                                        image == null ? null : () => _zoom(.8),
                                      ),
                                      if (_viewport.isEmpty)
                                        const SizedBox(width: 54)
                                      else
                                        ValueListenableBuilder<Matrix4>(
                                          valueListenable: _transform,
                                          builder: (_, matrix, _) => SizedBox(
                                            width: 54,
                                            child: Text(
                                              '${(matrix.getMaxScaleOnAxis() * 100).round()}%',
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                      _button(
                                        '放大',
                                        Icons.add_circle_outline,
                                        image == null
                                            ? null
                                            : () => _zoom(1.25),
                                      ),
                                    ]),
                                    _group([
                                      _button(
                                        '上一张',
                                        Icons.skip_previous_outlined,
                                        state.index <= 0
                                            ? null
                                            : () => _move(-1),
                                      ),
                                      Text(
                                        '${state.index + 1} / ${widget.request.images.length}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                      _button(
                                        '下一张',
                                        Icons.skip_next_outlined,
                                        state.index + 1 >=
                                                widget.request.images.length
                                            ? null
                                            : () => _move(1),
                                      ),
                                    ]),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: safePadding.top + 8,
                    right: safePadding.right + 8,
                    child: IconButton(
                      autofocus: tv,
                      tooltip: '关闭图片',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                  // Keep the toolbar and viewport stationary during an
                  // automatic upgrade, particularly on narrow screens.
                  if (image != null && loadingOriginal)
                    Positioned(
                      top: safePadding.top + 16,
                      left: safePadding.left + 16,
                      child: const Text('正在加载原图…'),
                    )
                  else if (state.exportMessage != null ||
                      (image != null && state.message != null) ||
                      image?.scaledPreview == true)
                    Positioned(
                      top: safePadding.top + 12,
                      left: safePadding.left + 16,
                      right: safePadding.right + 64,
                      child: Text(
                        state.exportMessage ??
                            state.message ??
                            '大图采用缩小预览，保存和复制使用原图',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
