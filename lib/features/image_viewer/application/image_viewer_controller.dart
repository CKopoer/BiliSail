import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/presentation/public_image_variant.dart';
import '../../../core/storage/image_byte_cache.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/image_export_service.dart';
import '../../../domain/viewer_image_cache.dart';
import '../domain/original_image.dart';

export '../../../domain/viewer_image_cache.dart' show ImageViewerPreview;

final originalImageRepositoryProvider = Provider<OriginalImageRepository>(
  (ref) => throw UnimplementedError('OriginalImageRepository'),
);
final imageViewerSessionProvider = Provider<Object>((ref) => 0);
final imageExportServiceProvider = Provider<ImageExportService>(
  (ref) => const UnsupportedImageExportService(),
);
final imageViewerControllerProvider = NotifierProvider.autoDispose
    .family<ImageViewerController, ImageViewerState, ImageViewerRequest>(
      ImageViewerController.new,
    );

final class ImageViewerRequest {
  ImageViewerRequest(
    List<Uri> images,
    int index, {
    this.findPreview,
    this.cache,
  }) : images = List.unmodifiable(images),
       initialIndex = index {
    if (this.images.isEmpty) throw ArgumentError.value(images, 'images');
  }
  final List<Uri> images;
  final int initialIndex;
  final ImageViewerPreview? Function(Uri)? findPreview;
  final ViewerImageCache? cache;

  Uri previewSource(int index) =>
      publicImageThumbnail(images[index], width: 1280, resizeAnimated: true);
}

final class _AdjacentRead {
  _AdjacentRead(this.source, AutomaticOriginalImageRepository repository) {
    result = repository.loadAutomatically(source, cancellation);
  }

  final Uri source;
  final cancellation = RequestCancellation();
  late final Future<OriginalImage?> result;
}

final class ImageViewerState {
  const ImageViewerState({
    required this.index,
    this.loading = true,
    this.image,
    this.message,
    this.exporting = false,
    this.exportMessage,
    this.originalRequested = false,
    this.isOriginal = false,
  });
  final int index;
  final bool loading;
  final OriginalImage? image;
  final String? message;
  final bool exporting;
  final String? exportMessage;
  final bool originalRequested;
  final bool isOriginal;

  ImageViewerState withExport(bool busy, [String? feedback]) =>
      ImageViewerState(
        index: index,
        loading: loading,
        image: image,
        message: message,
        exporting: busy,
        exportMessage: feedback,
        originalRequested: originalRequested,
        isOriginal: isOriginal,
      );
}

class ImageViewerController extends Notifier<ImageViewerState> {
  ImageViewerController(this.request);
  final ImageViewerRequest request;
  // Active albums keep encoded bytes even when the cross-route cache is off.
  static const _albumBudget = 128 * 1024 * 1024;
  var _album = ViewerImageCache(maxBytes: _albumBudget);
  RequestCancellation? _read;
  _AdjacentRead? _adjacent;
  int _generation = 0;
  bool _exporting = false;
  bool _disposed = false;
  bool _sessionChanged = false;

  @override
  ImageViewerState build() {
    ref.listen(imageViewerSessionProvider, (previous, next) {
      if (previous == next) return;
      _sessionChanged = true;
      _clear();
      _album = ViewerImageCache(maxBytes: _albumBudget);
      state = ImageViewerState(
        index: state.index,
        loading: false,
        message: '账号会话已变化，请重新加载图片',
        exporting: _exporting,
      );
    });
    ref.onDispose(() {
      _disposed = true;
      _clear();
    });
    final index = request.initialIndex.clamp(0, request.images.length - 1);
    final resolved = _resolved(index);
    final cached = resolved ?? _listPreview(index);
    final loading = resolved == null && cached?.isOriginal != true;
    return ImageViewerState(
      index: index,
      image: cached?.image,
      loading: loading,
      isOriginal: cached?.isOriginal ?? false,
      originalRequested: loading
          ? request.previewSource(index) == request.images[index] ||
                ref.read(originalImageRepositoryProvider)
                    is AutomaticOriginalImageRepository
          : cached?.isOriginal ?? false,
    );
  }

  void _clear() {
    ++_generation;
    _read?.cancel();
    _read = null;
    cancelAdjacent();
    _album.close();
  }

  // Only public, transformable CDN URLs qualify for sharing across routes.
  // Signed resources and private messages stay within the current album.
  ViewerImageCache? _shared(int index) =>
      !_sessionChanged && request.previewSource(index) != request.images[index]
      ? request.cache
      : null;

  Uri _key(int index) {
    final uri = request.images[index];
    return uri.scheme == 'http' ? uri.replace(scheme: 'https') : uri;
  }

  ImageViewerPreview? _resolved(int index) {
    final key = _key(index);
    final local = _album.lookup(key);
    final shared = _shared(index)?.lookup(key);
    final entry = local?.isOriginal == true ? local : shared ?? local;
    if (entry != null && local != entry) _album.put(key, entry);
    return entry;
  }

  ImageViewerPreview? cachedPreview(int index) =>
      _resolved(index) ?? _listPreview(index);

  ImageViewerPreview? _listPreview(int index) {
    if (_sessionChanged) return null;
    final preview = request.findPreview?.call(request.images[index]);
    if (preview != null && preview.isOriginal) {
      _album.put(_key(index), preview);
    }
    return preview;
  }

  void _remember(int index, OriginalImage image, {required bool original}) {
    final entry = (image: image, isOriginal: original);
    final key = _key(index);
    _album.put(key, entry);
    _shared(index)?.put(key, entry);
  }

  void cancelAdjacent() {
    _adjacent?.cancellation.cancel();
    _adjacent = null;
  }

  /// Keep the visible page and any transfer already adopted by it. A pressure
  /// notification must not cancel an export or change the viewer's selection.
  void trimInactiveImages() {
    cancelAdjacent();
    final key = _key(state.index);
    final current = _album.lookup(key);
    _album.close();
    _album = ViewerImageCache(maxBytes: _albumBudget);
    if (current != null) _album.put(key, current);
  }

  // There is exactly one speculative slot. A drag can redirect it even while
  // the current page is loading. Selection takes over the same GET and token.
  Future<OriginalImage?> prepareAdjacent(int index) async {
    if (index < 0 ||
        index >= request.images.length ||
        (index - state.index).abs() != 1 ||
        _sessionChanged) {
      return null;
    }
    final source = request.images[index];
    if (_adjacent?.source != source) cancelAdjacent();
    final resolved = _resolved(index);
    if (resolved != null) return resolved.image;
    if (_key(index) == _key(state.index) ||
        request.previewSource(index) == source ||
        _listPreview(index)?.isOriginal == true) {
      return null;
    }
    final repository = ref.read(originalImageRepositoryProvider);
    if (repository is! AutomaticOriginalImageRepository) return null;
    final read = _adjacent ??= _AdjacentRead(source, repository);
    try {
      final image = await read.result;
      if (!identical(read, _adjacent) || image == null) return null;
      _adjacent = null;
      _remember(index, image, original: true);
      return image;
    } on Exception {
      // Speculation is silent. A visible page can retry normally.
      if (identical(read, _adjacent)) _adjacent = null;
      return null;
    }
  }

  Future<void> load([int? index]) => _load(index ?? state.index);

  Future<void> retry() => _load(state.index, original: state.originalRequested);

  Future<void> loadOriginal() async {
    if (state.isOriginal) return;
    await _load(state.index, original: true);
  }

  Future<void> _load(int next, {bool original = false}) async {
    if (next < 0 || next >= request.images.length) return;
    if (_read != null &&
        next == state.index &&
        (!original || state.originalRequested)) {
      return;
    }
    final source = request.images[next];
    final preview = request.previewSource(next);
    final canPreview = preview != source;
    final repository = ref.read(originalImageRepositoryProvider);
    final resolved = _resolved(next);
    final cached = original ? null : resolved ?? _listPreview(next);
    final automatic =
        !original &&
        repository is AutomaticOriginalImageRepository &&
        resolved == null &&
        cached?.isOriginal != true;
    final retained = original && next == state.index
        ? state.image
        : cached?.image;
    _read?.cancel();
    final generation = ++_generation;
    final pending = _adjacent;
    _adjacent = null;
    final adopted = automatic && pending?.source == source ? pending : null;
    if (adopted == null) pending?.cancellation.cancel();

    if (cached != null && !automatic) {
      _read = null;
      // A long album may still have a page evicted from the smaller shared
      // cache. Make the page actually revisited eligible for reopening again.
      if (resolved != null) _shared(next)?.put(_key(next), resolved);
      state = ImageViewerState(
        index: next,
        loading: false,
        image: cached.image,
        exporting: _exporting,
        originalRequested: cached.isOriginal,
        isOriginal: cached.isOriginal,
      );
      return;
    }
    final cancellation = adopted?.cancellation ?? RequestCancellation();
    _read = cancellation;
    bool stale() => generation != _generation || cancellation.isCancelled;
    var requestingOriginal = automatic || original || !canPreview;
    var cachePreview = false;
    state = ImageViewerState(
      index: next,
      image: retained,
      exporting: _exporting,
      originalRequested: requestingOriginal,
    );
    try {
      if (automatic) {
        OriginalImage? upgraded;
        try {
          upgraded =
              await (adopted?.result ??
                  repository.loadAutomatically(source, cancellation));
          cachePreview = upgraded == null;
        } on Exception {
          if (stale()) return;
          if (!canPreview || retained != null) rethrow;
        }
        if (stale()) return;
        final fitted =
            retained != null &&
            (retained.width >= 1280 || retained.height >= 1280);
        if (upgraded != null) {
          _remember(next, upgraded, original: true);
        } else if (fitted && canPreview) {
          _remember(next, retained, original: false);
        }
        if (upgraded != null || !canPreview || fitted) {
          state = ImageViewerState(
            index: next,
            loading: false,
            image: upgraded ?? retained,
            exporting: _exporting,
            originalRequested: true,
            isOriginal: upgraded != null,
            message: upgraded == null && retained == null
                ? '原图大小未知或超过自动加载上限，请手动查看'
                : null,
          );
          return;
        }
        // An oversized original should not leave a tiny grid tile as the
        // best available image. Keep it visible while the fitted preview loads.
        requestingOriginal = false;
        state = ImageViewerState(
          index: next,
          image: retained,
          exporting: _exporting,
        );
      }
      final image = await repository.load(
        requestingOriginal ? source : preview,
        cancellation,
      );
      if (stale()) return;
      if (requestingOriginal || cachePreview) {
        _remember(next, image, original: requestingOriginal);
      }
      state = ImageViewerState(
        index: next,
        loading: false,
        image: image,
        exporting: _exporting,
        originalRequested: requestingOriginal,
        isOriginal: requestingOriginal,
      );
    } catch (error) {
      if (stale()) return;
      final label = requestingOriginal ? '原图' : '预览图';
      state = ImageViewerState(
        index: next,
        loading: false,
        exporting: _exporting,
        image: retained,
        originalRequested: requestingOriginal,
        message: switch (error) {
          ImageLoadCancelled() => '图片加载已取消',
          OriginalImageLimit() || ImageResponseTooLarge() =>
            '$label超过安全加载上限（32 MiB／约 6711 万像素），请在官方页面查看',
          TimeoutException() => '$label加载超时，请重试',
          HttpException() || SocketException() => '$label下载失败，请重试',
          _ => '$label无法读取，请重试',
        },
      );
    } finally {
      if (generation == _generation) _read = null;
    }
  }

  Future<void> export({required bool save}) async {
    final image = state.image;
    if (image == null || _exporting) return;
    final generation = _generation;
    _exporting = true;
    state = state.withExport(true);
    String feedback;
    try {
      final service = ref.read(imageExportServiceProvider);
      if (save) {
        final path = await service.save(image.bytes);
        feedback = '已保存到 $path';
      } else {
        await service.copy(image.bytes);
        feedback = '图片已复制到剪贴板';
      }
    } on TimeoutException {
      feedback = save ? '保存操作超时，请先检查系统图片目录' : '复制操作超时，请先尝试粘贴确认结果';
    } catch (_) {
      // Native errors can contain local paths; show a stable user-facing error.
      feedback = save ? '图片保存失败，请检查目录权限和剩余空间后重试' : '图片复制失败，请重试';
    } finally {
      _exporting = false;
    }
    if (_disposed) return;
    state = state.withExport(
      false,
      generation == _generation ? feedback : null,
    );
  }
}
