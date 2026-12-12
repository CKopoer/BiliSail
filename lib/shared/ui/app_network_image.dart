import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/presentation/app_image_provider.dart';
import '../../core/presentation/workspace_activity.dart';
import '../../core/presentation/television_scope.dart';
import '../../core/storage/image_byte_cache.dart';

final class AppImageCacheScope extends InheritedNotifier<AppImageCache> {
  const AppImageCacheScope({
    super.key,
    required AppImageCache cache,
    required super.child,
  }) : super(notifier: cache);

  static AppImageCache? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AppImageCacheScope>()
      ?.notifier;
}

/// A retained page keeps ready frames while an ancestor horizontal pager moves
/// it offscreen. Its own scroll viewports still release offscreen frames, and
/// image requests still require visibility in every ancestor viewport.
final class AppImagePageViewport extends SingleChildRenderObjectWidget {
  const AppImagePageViewport({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAppImagePageViewport();
}

final class _RenderAppImagePageViewport extends RenderProxyBox {}

final _imageVisibilityChecks = _ImageVisibilityChecks();
final _imageScrollObservers = Expando<_ImageScrollObserver>();

/// Each position has one listener, regardless of the number of visible images.
final class _ImageScrollObserver {
  _ImageScrollObserver(this.position) {
    position.addListener(_onScroll);
  }

  final ScrollPosition position;
  final images = <_AppNetworkImageState>{};

  void _onScroll() {
    for (final image in List.of(images)) {
      image._onScrollChanged();
    }
  }

  void remove(_AppNetworkImageState image) {
    images.remove(image);
    if (images.isEmpty) {
      position.removeListener(_onScroll);
      _imageScrollObservers[position] = null;
    }
  }
}

/// Merge layout/scroll invalidations into one callback after the current layout.
final class _ImageVisibilityChecks {
  final pending = <_AppNetworkImageState>{};
  bool _scheduled = false;

  void schedule(_AppNetworkImageState image) {
    pending.add(image);
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      final images = List.of(pending);
      pending.clear();
      final geometry = _ImageViewportGeometry();
      for (final image in images) {
        if (!image.mounted) continue;
        try {
          image._checkVisibility(geometry);
        } catch (error, stack) {
          // Preserve the framework's per-callback error isolation after merging
          // callbacks: one invalid render tree must not starve other images.
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'BiliSail image visibility',
              context: ErrorDescription('while checking an image viewport'),
            ),
          );
        }
      }
    }, debugLabel: 'AppNetworkImage.visibility');
    WidgetsBinding.instance.ensureVisualUpdate();
  }
}

/// Bounds and transforms are shared only within one post-layout batch. Never
/// reuse a previous frame's geometry across scrolling, resize or animations.
final class _ImageViewportGeometry {
  final _bounds = <RenderAbstractViewport, Rect>{};
  final _transforms =
      <(RenderAbstractViewport, RenderAbstractViewport), Matrix4>{};

  Rect bounds(RenderAbstractViewport viewport) =>
      _bounds.putIfAbsent(viewport, () => viewport.paintBounds);

  Matrix4 transform(RenderAbstractViewport from, RenderAbstractViewport to) =>
      _transforms.putIfAbsent((from, to), () => from.getTransformTo(to));
}

typedef _ImageViewport = ({RenderAbstractViewport viewport, bool insidePage});

/// Public covers and avatars share one provider across tabs. No caller headers
/// are accepted, so account credentials cannot leak to CDN image requests.
final class AppNetworkImage extends StatefulWidget {
  const AppNetworkImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit,
    this.alignment = Alignment.center,
    this.errorBuilder,
    this.loadingBuilder,
    this.frameBuilder,
    this.excludeFromSemantics = false,
    this.semanticLabel,
    this.cacheWidth,
    this.cacheHeight,
    this.maxRetries = 0,
    this.viewerOriginal,
  }) : assert(maxRetries >= 0);
  final String url;
  final double? width, height;
  final BoxFit? fit;
  final AlignmentGeometry alignment;
  final ImageErrorWidgetBuilder? errorBuilder;
  final ImageLoadingBuilder? loadingBuilder;
  final ImageFrameBuilder? frameBuilder;
  final bool excludeFromSemantics;
  final String? semanticLabel;
  final int? cacheWidth, cacheHeight;
  // The untransformed source for an image that opens in the shared viewer.
  final Uri? viewerOriginal;

  /// Additional attempts for failed valid URLs, paused outside the viewport.
  ///
  /// The budget belongs to this widget's URL, decode size and cache scope.
  final int maxRetries;

  @override
  State<AppNetworkImage> createState() => _AppNetworkImageState();
}

final class _AppNetworkImageState extends State<AppNetworkImage> {
  final _positions = <ScrollPosition>{};
  List<ScrollableState>? _scrollAncestors;
  StreamSubscription<void>? _capacitySubscription;
  AppImageCache? _waitingCache;
  bool _active = true;
  bool _economy = false;
  bool _visible = false;
  ImageLoadPriority _priority = ImageLoadPriority.prefetch;
  bool _visibilityChecked = false;
  bool _retryScheduled = false;
  Timer? _loadRetryTimer;
  ({Object error, StackTrace? stack})? _loadFailure;
  int _loadRetries = 0;
  bool _hasFrame = false;
  int? _trimRevision;
  ImageProvider<Object>? _provider;
  (AppImageCache?, int?, String, int?, int?, Uri?)? _providerConfiguration;
  Widget? _image;
  _RetainedImageProvider? _source;
  int _attempt = 0;
  RenderBox? _visibilityBox;
  List<_ImageViewport>? _viewports;
  Size? _viewportSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasActive = _active;
    final economy = TelevisionScope.maybeOf(context)?.economy == true;
    if (_economy != economy) _visibilityChecked = false;
    _economy = economy;
    _active =
        TickerMode.valuesOf(context).enabled &&
        WorkspaceActivity.isVisible(context);
    if (_active && !wasActive) _visibilityChecked = false;
    // Observe viewport changes without rebuilding the whole list on scroll.
    final viewportSize = MediaQuery.maybeSizeOf(context);
    final resized = _viewportSize != viewportSize;
    _viewportSize = viewportSize;
    Scrollable.maybeOf(context);
    final positionsChanged = _syncScrollPositions();
    if (!_active) {
      _visible = false;
      _stopWaiting();
      _cancelLoadRetry();
      _source?.releaseDemand();
      if (_economy) {
        _hasFrame = false;
        _releaseSource();
      }
      _imageVisibilityChecks.pending.remove(this);
    } else if (!wasActive ||
        resized ||
        positionsChanged ||
        !_visibilityChecked) {
      _scheduleVisibilityCheck();
    }
  }

  @override
  void didUpdateWidget(AppNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _image = null;
    // Configuration updates do not reparent the element. Scroll dependencies
    // and activate/deactivate own ancestry changes; layout owns size changes.
    if (oldWidget.url != widget.url ||
        oldWidget.cacheWidth != widget.cacheWidth ||
        oldWidget.cacheHeight != widget.cacheHeight ||
        oldWidget.viewerOriginal != widget.viewerOriginal) {
      _stopWaiting();
      _resetLoadRetries();
      _hasFrame = false;
      _provider = null;
      _releaseSource();
      ++_attempt;
      _scheduleVisibilityCheck();
    }
    if (oldWidget.width != widget.width || oldWidget.height != widget.height) {
      _scheduleVisibilityCheck();
    }
    if (oldWidget.maxRetries != widget.maxRetries) _resetLoadRetries();
  }

  bool _syncScrollPositions() {
    final positions = <ScrollPosition>{};
    if (_active) {
      final ancestors = _scrollAncestors ??= _findScrollAncestors();
      for (final ancestor in ancestors) {
        positions.add(ancestor.position);
      }
    }
    final changed =
        positions.length != _positions.length ||
        !_positions.containsAll(positions);
    for (final position in _positions.difference(positions)) {
      _imageScrollObservers[position]?.remove(this);
    }
    for (final position in positions.difference(_positions)) {
      (_imageScrollObservers[position] ??= _ImageScrollObserver(
        position,
      )).images.add(this);
    }
    _positions
      ..clear()
      ..addAll(positions);
    return changed;
  }

  List<ScrollableState> _findScrollAncestors() {
    final ancestors = <ScrollableState>[];
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        ancestors.add(element.state as ScrollableState);
      }
      return true;
    });
    return ancestors;
  }

  void _onScrollChanged() {
    if (!mounted || !_active) return;
    // A still-mounted image can return before the post-layout check (notably
    // SingleChildScrollView). Re-admit only decoded frames here; new requests
    // continue to wait for the authoritative check after layout.
    final provider = _provider;
    if (!_visible &&
        SchedulerBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks &&
        provider is AppImageProvider &&
        provider.hasDecodedFrame &&
        _readVisibility().visible) {
      setState(() => _visible = true);
    }
    _scheduleVisibilityCheck();
  }

  List<_ImageViewport> _viewportsFor(RenderBox box) {
    final cached = _viewports;
    if (identical(box, _visibilityBox) && cached != null) return cached;
    _visibilityBox = box;
    final viewports = <_ImageViewport>[];
    RenderObject? ancestor = box.parent;
    var insidePage = true;
    while (ancestor != null) {
      if (ancestor is _RenderAppImagePageViewport) insidePage = false;
      if (ancestor is RenderAbstractViewport) {
        viewports.add((viewport: ancestor, insidePage: insidePage));
      }
      ancestor = ancestor.parent;
    }
    return _viewports = viewports;
  }

  ({bool visible, bool visibleInPage, ImageLoadPriority priority})
  _readVisibility([_ImageViewportGeometry? sharedGeometry]) {
    final box = context.findRenderObject();
    var visible = _active && box is RenderBox && box.hasSize;
    var visibleInPage = visible;
    var inViewport = visible;
    if (visible) {
      // Cache ancestry until layout/reparenting, never pixel coordinates.
      final viewports = _viewportsFor(box);
      if (viewports.isNotEmpty) {
        final geometry = sharedGeometry ?? _ImageViewportGeometry();
        final nearest = viewports.first.viewport;
        final local = box.getTransformTo(nearest);
        // Intrinsic-sized images can have no area before their first frame.
        final paintBounds = box.paintBounds.isEmpty
            ? Rect.fromLTWH(box.paintBounds.left, box.paintBounds.top, 1, 1)
            : box.paintBounds;
        for (final entry in viewports) {
          final transform = identical(entry.viewport, nearest)
              ? local
              : (geometry.transform(nearest, entry.viewport).clone()
                  ..multiply(local));
          // Compose matrices before transforming the rectangle. Repeatedly
          // transforming axis-aligned bounds would overestimate rotated images.
          final bounds = MatrixUtils.transformRect(transform, paintBounds);
          final viewportBounds = geometry.bounds(entry.viewport);
          final viewport = viewportBounds.inflate(_economy ? 80 : 160);
          if (!bounds.overlaps(viewport)) visible = false;
          if (!bounds.overlaps(viewportBounds)) inViewport = false;
          // Keep a ready frame during page swipes, but release it for inner
          // scrolling or outer vertical clipping.
          if (entry.insidePage || _economy
              ? !bounds.overlaps(viewport)
              : bounds.bottom <= viewport.top ||
                    bounds.top >= viewport.bottom) {
            visibleInPage = false;
          }
        }
      }
    }
    return (
      visible: visible,
      visibleInPage: visibleInPage,
      priority: inViewport
          ? ImageLoadPriority.visible
          : ImageLoadPriority.prefetch,
    );
  }

  void _scheduleVisibilityCheck() {
    if (mounted && _active) _imageVisibilityChecks.schedule(this);
  }

  void _invalidateVisibilityGeometry() {
    _visibilityBox = null;
    _viewports = null;
  }

  void _onImageLayout() {
    // Layout changes coordinates, not ancestry. Read fresh coordinates in the
    // batch while retaining the viewport chain until dependencies/reparenting.
    _scheduleVisibilityCheck();
  }

  void _checkVisibility(_ImageViewportGeometry geometry) {
    final (:visible, :visibleInPage, :priority) = _readVisibility(geometry);
    _priority = priority;
    _source?.setPriority(priority);
    if (!visible) {
      _cancelLoadRetry();
      _source?.releaseDemand();
      if (!_hasFrame && _source?.hasCachedFrame != true) {
        _releaseSource();
      }
    }
    _visibilityChecked = true;
    // A cached animation can report an error before frameBuilder runs.
    // Release its admitted stream too, even when only the error is painted.
    final releaseFrame =
        _active &&
        !visibleInPage &&
        (_hasFrame || _source?.hasCachedFrame == true);
    if (visible != _visible || releaseFrame) {
      if (!visible) _stopWaiting();
      _visible = visible;
      // A ready frame already stays on screen during page swipes/restoration.
      // Demand/geometry changes alone do not change its rendered subtree.
      if (!_hasFrame || releaseFrame) {
        setState(() {
          if (releaseFrame) _hasFrame = false;
        });
      }
    }
    if (visible) _scheduleLoadRetry();
  }

  void _cancelLoadRetry() {
    _loadRetryTimer?.cancel();
    _loadRetryTimer = null;
  }

  void _resetLoadRetries() {
    _cancelLoadRetry();
    _loadFailure = null;
    _loadRetries = 0;
  }

  void _scheduleLoadRetry() {
    if (_loadRetryTimer != null ||
        _loadFailure == null ||
        !_active ||
        !_visible ||
        _loadRetries >= widget.maxRetries) {
      return;
    }
    // Keep transient CDN failures bounded without immediately replaying a burst
    // of failed covers. Queue admission has its separate capacity listener.
    final delay = Duration(milliseconds: 500 * (1 << _loadRetries));
    _loadRetryTimer = Timer(delay, () {
      _loadRetryTimer = null;
      if (!mounted || !_active || !_visible || _loadFailure == null) return;
      setState(() {
        ++_loadRetries;
        _loadFailure = null;
        _hasFrame = false;
        // A new Image state and lease must not reuse the failed completer.
        _releaseSource();
        ++_attempt;
      });
    });
  }

  void _stopWaiting() {
    final subscription = _capacitySubscription;
    _capacitySubscription = null;
    _waitingCache = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  void _waitForCapacity(AppImageCache cache) {
    if (!_active || !_visible) return;
    if (!identical(cache, _waitingCache)) {
      _stopWaiting();
      _waitingCache = cache;
      _capacitySubscription = cache.bytes.capacityChanges.listen(
        (_) => _retryWhenAvailable(cache),
      );
    }
    // Cover a completion that occurred between admission failure and listening.
    _retryWhenAvailable(cache);
  }

  void _retryWhenAvailable(AppImageCache cache) {
    if (_retryScheduled || !cache.bytes.hasCapacity) return;
    _retryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retryScheduled = false;
      if (!mounted ||
          !_active ||
          !_visible ||
          !identical(cache, _waitingCache) ||
          !cache.bytes.hasCapacity) {
        return;
      }
      _stopWaiting();
      // The failed completer was evicted by AppImageProvider. A fresh Image
      // state resolves the same URL again; ordinary rebuilds keep their stream.
      setState(() {
        _hasFrame = false;
        _releaseSource();
        ++_attempt;
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget _placeholder(BuildContext context) {
    final child = SizedBox(width: widget.width, height: widget.height);
    return widget.frameBuilder?.call(context, child, null, false) ?? child;
  }

  void _releaseSource() {
    _image = null;
    _source?.release();
    _source = null;
  }

  ImageProvider<Object>? _resolveProvider(AppImageCache? cache) {
    final configuration = (
      cache,
      cache?.bytes.generation,
      widget.url,
      widget.cacheWidth,
      widget.cacheHeight,
      widget.viewerOriginal,
    );
    if (_providerConfiguration == configuration) return _provider;
    _resetLoadRetries();
    _providerConfiguration = configuration;
    final source = Uri.tryParse(widget.url);
    final normalized = source != null && source.scheme == 'http'
        ? source.replace(scheme: 'https').toString()
        : widget.url;
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.host.isEmpty) {
      _provider = null;
      return null;
    }
    final provider = cache == null || !ImageByteCache.isPublicImageUri(uri)
        ? ResizeImage.resizeIfNeeded(
            widget.cacheWidth,
            widget.cacheHeight,
            NetworkImage(
              normalized,
              headers: const {'Referer': 'https://www.bilibili.com/'},
            ),
          )
        : AppImageProvider(
            cache: cache,
            url: normalized,
            cacheWidth: widget.cacheWidth,
            cacheHeight: widget.cacheHeight,
            viewerOriginal: widget.viewerOriginal,
          );
    return _provider = provider;
  }

  @override
  Widget build(BuildContext context) {
    final cache = AppImageCacheScope.maybeOf(context);
    if (!_active && _trimRevision != cache?.trimRevision) {
      _hasFrame = false;
      _releaseSource();
    }
    _trimRevision = cache?.trimRevision;
    final provider = _resolveProvider(cache);
    if (provider == null) {
      return widget.errorBuilder?.call(
            context,
            const ImageLoadCancelled(),
            StackTrace.empty,
          ) ??
          const SizedBox.shrink();
    }
    if (_source case final previous? when previous.provider != provider) {
      _releaseSource();
      _hasFrame = false;
      ++_attempt;
    }
    // Cached pixels can appear in the first build of a lazy-list child. The
    // first layout still releases an offscreen frame, preventing permanent
    // leases outside the viewport or loading any uncached hidden image.
    final cachedFirstFrame =
        _active &&
        !_visibilityChecked &&
        provider is AppImageProvider &&
        provider.hasDecodedFrame;
    final showImage = (_visible && _active) || _hasFrame || cachedFirstFrame;
    final retained = showImage
        ? (_source ??= _RetainedImageProvider(provider, _priority))
        : null;
    if (!showImage) _releaseSource();
    return _ImageViewportProbe(
      onLayout: _onImageLayout,
      // A retained page can still be painted by the horizontal pager before
      // its routed selection changes. Keep its ready frame, while TickerMode
      // pauses the stream listener. Offscreen images on active lists still
      // release their frames, so retention is limited to the departing view.
      child: TickerMode(
        enabled: _active,
        child: retained == null
            ? _placeholder(context)
            : _buildImage(retained, cache),
      ),
    );
  }

  Widget _buildImage(_RetainedImageProvider retained, AppImageCache? cache) {
    if (_loadFailure case final failure?) {
      return _buildLoadError(context, failure.error, failure.stack);
    }
    return _image ??= _createImage(retained, cache);
  }

  Widget _buildLoadError(
    BuildContext context,
    Object error,
    StackTrace? stack,
  ) {
    final builder = widget.errorBuilder;
    if (builder != null) return builder(context, error, stack);
    Error.throwWithStackTrace(error, stack ?? StackTrace.current);
  }

  Widget _createImage(_RetainedImageProvider retained, AppImageCache? cache) {
    final image = Image(
      key: ValueKey(_attempt),
      image: retained.image,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      alignment: widget.alignment,
      excludeFromSemantics: widget.excludeFromSemantics,
      semanticLabel: widget.semanticLabel,
      errorBuilder: (context, error, stack) {
        if (error is ImageLoadCancelled) return _placeholder(context);
        if (error is ImageQueueFull && cache != null) {
          _waitForCapacity(cache);
          return _placeholder(context);
        }
        if (widget.maxRetries > 0 && identical(_source, retained)) {
          _loadFailure = (error: error, stack: stack);
          _scheduleLoadRetry();
        }
        return _buildLoadError(context, error, stack);
      },
      loadingBuilder: widget.loadingBuilder,
      frameBuilder: (context, child, frame, synchronous) {
        _hasFrame = frame != null;
        if (_hasFrame) {
          _loadFailure = null;
          _cancelLoadRetry();
          retained.releaseDemand();
        }
        return widget.frameBuilder?.call(context, child, frame, synchronous) ??
            child;
      },
      gaplessPlayback: true,
    );
    return retained.hasCachedFrame
        ? _CachedStreamImage(key: image.key, image: image, provider: retained)
        : image;
  }

  @override
  void deactivate() {
    _cancelLoadRetry();
    _imageVisibilityChecks.pending.remove(this);
    for (final position in _positions) {
      _imageScrollObservers[position]?.remove(this);
    }
    _positions.clear();
    _scrollAncestors = null;
    _invalidateVisibilityGeometry();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _visibilityChecked = false;
    _syncScrollPositions();
    _scheduleVisibilityCheck();
  }

  @override
  void dispose() {
    _cancelLoadRetry();
    _stopWaiting();
    _releaseSource();
    super.dispose();
  }
}

/// Image resolves again when TickerMode changes. Reuse this widget's admitted
/// stream even with caching disabled, so hiding a ready frame cannot initiate
/// another transfer. The lease ends with the image's viewport/source lifetime.
final class _RetainedImageProvider extends ImageProvider<Object> {
  _RetainedImageProvider(this.provider, ImageLoadPriority priority) {
    final source = provider;
    if (source is AppImageProvider) {
      _consumer = source.acquireConsumer(priority);
    }
    if (source is AppImageProvider && source.hasDecodedFrame) {
      final stream = source.createStream(ImageConfiguration.empty);
      final completer = stream.completer;
      if (completer != null) {
        _retain(completer);
        _hasCachedFrame = true;
      }
    }
  }

  final ImageProvider<Object> provider;
  final _lease = _ImageStreamLease();
  AppImageConsumer? _consumer;
  bool _released = false;
  bool _hasCachedFrame = false;
  bool get hasCachedFrame => _hasCachedFrame;

  // NetworkImage already reuses Flutter's decoded cache. The app provider
  // needs a widget lease because its cache can be explicitly disabled.
  ImageProvider<Object> get image =>
      provider is AppImageProvider ? this : provider;

  @override
  Future<Object> obtainKey(ImageConfiguration configuration) =>
      provider.obtainKey(configuration);

  @override
  ImageStream createStream(ImageConfiguration configuration) {
    if (_released) return ImageStream();
    final retained = _lease.completer;
    final stream = retained == null
        ? provider.createStream(configuration)
        : (ImageStream()..setCompleter(retained));
    final completer = stream.completer;
    if (completer != null) _retain(completer);
    return stream;
  }

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    Object key,
    ImageErrorListener handleError,
  ) {
    if (_released) return;
    if (stream.completer != null) return;
    final completer = _lease.completer;
    if (completer != null) {
      stream.setCompleter(completer);
      return;
    }
    provider.resolveStreamForKey(configuration, stream, key, handleError);
    final resolved = stream.completer;
    if (resolved != null) _retain(resolved);
  }

  void _retain(ImageStreamCompleter completer) {
    if (_released) return;
    if (identical(completer, _lease.completer)) return;
    _releaseStream();
    _lease.completer = completer;
    _lease.handle = completer.keepAlive();
  }

  void release() {
    // ScrollAwareImageProvider may still have a deferred resolution callback
    // until the old Image is unmounted on the next frame.
    _released = true;
    releaseDemand();
    _releaseStream();
  }

  void setPriority(ImageLoadPriority priority) =>
      _consumer?.setPriority(priority);

  void releaseDemand() {
    _consumer?.release();
    _consumer = null;
  }

  void _releaseStream() {
    _lease.handle?.dispose();
    _lease.handle = null;
    _lease.completer = null;
  }
}

final class _ImageStreamLease {
  ImageStreamCompleter? completer;
  ImageStreamCompleterHandle? handle;
}

/// Image's implicit ScrollAwareImageProvider cannot see our decoded cache.
/// Only already decoded streams take this path; pending and uncached images
/// keep Flutter's scroll deferral, error and download-progress handling.
final class _CachedStreamImage extends StatefulWidget {
  const _CachedStreamImage({
    super.key,
    required this.image,
    required this.provider,
  });

  final Image image;
  final _RetainedImageProvider provider;

  @override
  State<_CachedStreamImage> createState() => _CachedStreamImageState();
}

final class _CachedStreamImageState extends State<_CachedStreamImage> {
  ImageStream? _stream;
  ImageConfiguration? _configuration;
  ImageInfo? _info;
  int? _frame;
  bool _synchronous = false;
  bool _listening = false;
  Object? _error;
  StackTrace? _stack;
  late final _listener = ImageStreamListener(
    _onFrame,
    reportErrors: false,
    onError: (error, stack) => setState(() {
      _error = error;
      _stack = stack;
    }),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_CachedStreamImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.provider, widget.provider)) {
      _configuration = null;
      _resolve();
    } else if (oldWidget.image.width != widget.image.width ||
        oldWidget.image.height != widget.image.height) {
      _resolve();
    }
  }

  void _resolve() {
    final image = widget.image;
    final configuration = createLocalImageConfiguration(
      context,
      size: image.width != null && image.height != null
          ? Size(image.width!, image.height!)
          : null,
    );
    // TickerMode changes frequently on retained pages. A ready stream only
    // needs to toggle its listener unless its actual image config changed.
    final next = configuration == _configuration && _stream != null
        ? _stream!
        : widget.provider.resolve(configuration);
    _configuration = configuration;
    if (_stream?.key != next.key) {
      _stopListening();
      _replaceInfo(null);
      _frame = null;
      _synchronous = false;
      _error = null;
      _stack = null;
      _stream = next;
    }
    if (TickerMode.valuesOf(context).enabled) {
      if (!_listening) {
        _listening = true;
        next.addListener(_listener);
      }
    } else {
      _stopListening();
    }
  }

  void _stopListening() {
    if (_listening) _stream?.removeListener(_listener);
    _listening = false;
  }

  void _replaceInfo(ImageInfo? info) {
    final previous = _info;
    _info = info;
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  void _onFrame(ImageInfo info, bool synchronous) => setState(() {
    _replaceInfo(info);
    _frame = (_frame ?? -1) + 1;
    _synchronous = _synchronous || synchronous;
    _error = null;
    _stack = null;
  });

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    if (_error case final error?) {
      return image.errorBuilder?.call(context, error, _stack) ??
          const SizedBox.shrink();
    }
    Widget child = RawImage(
      image: _info?.image,
      width: image.width,
      height: image.height,
      scale: _info?.scale ?? 1,
      fit: image.fit,
      alignment: image.alignment,
      invertColors: MediaQuery.maybeInvertColorsOf(context) ?? false,
      filterQuality: image.filterQuality,
    );
    if (!image.excludeFromSemantics) {
      child = Semantics(
        container: image.semanticLabel != null,
        image: true,
        label: image.semanticLabel ?? '',
        child: child,
      );
    }
    child =
        image.frameBuilder?.call(context, child, _frame, _synchronous) ?? child;
    return image.loadingBuilder?.call(context, child, null) ?? child;
  }

  @override
  void dispose() {
    _stopListening();
    _replaceInfo(null);
    super.dispose();
  }
}

/// Forward intrinsic/dry layout like the original Image. LayoutBuilder would
/// prevent consumers such as rich text and IntrinsicHeight rows from measuring.
final class _ImageViewportProbe extends SingleChildRenderObjectWidget {
  const _ImageViewportProbe({required this.onLayout, required super.child});
  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderImageViewportProbe(onLayout);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderImageViewportProbe renderObject,
  ) {
    renderObject.onLayout = onLayout;
  }
}

final class _RenderImageViewportProbe extends RenderProxyBox {
  _RenderImageViewportProbe(this.onLayout);
  VoidCallback onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout();
  }
}
