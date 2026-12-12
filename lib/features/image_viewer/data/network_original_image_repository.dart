import 'dart:async';
import 'dart:ui' as ui;

import '../../../core/storage/image_byte_cache.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/original_image.dart';

/// Loads the preview or original URL selected by the viewer, without credentials
/// or disk persistence. The viewer owns cancellation and memory.
final class NetworkOriginalImageRepository
    implements AutomaticOriginalImageRepository {
  NetworkOriginalImageRepository({this.loader = loadPublicImage});
  final ImageByteLoader loader;
  static const maxBytes = 32 * 1024 * 1024;
  static const automaticMaxBytes = 8 * 1024 * 1024;
  static const timeout = Duration(seconds: 30);

  @override
  Future<OriginalImage> load(
    Uri source,
    RequestCancellation cancellation,
  ) async => _load(_publicSource(source), cancellation);

  @override
  Future<OriginalImage?> loadAutomatically(
    Uri source,
    RequestCancellation cancellation,
  ) async {
    try {
      return await _load(_publicSource(source), cancellation, automatic: true);
    } on ImageResponseTooLarge {
      return null;
    } on OriginalImageLimit {
      return null;
    }
  }

  Uri _publicSource(Uri source) {
    final uri = source.scheme == 'http'
        ? source.replace(scheme: 'https')
        : source;
    if (!ImageByteCache.isPublicImageUri(uri)) {
      throw const FormatException('Unsupported original image');
    }
    return uri;
  }

  Future<OriginalImage> _load(
    Uri uri,
    RequestCancellation cancellation, {
    bool automatic = false,
  }) async {
    final request = ImageLoadRequest(
      maxBytes: automatic ? automaticMaxBytes : maxBytes,
      timeout: timeout,
      requireKnownLength: automatic,
    );
    cancellation.onCancel(request.cancel);
    request.check();
    final bytes = await loader(uri, request).timeout(
      timeout,
      onTimeout: () {
        request.cancel();
        throw TimeoutException('Original image deadline exceeded');
      },
    );
    request.check();
    if (bytes.isEmpty || bytes.length > request.maxBytes) {
      throw const OriginalImageLimit();
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      request.check();
      if (!OriginalImage.acceptsDimensions(
        descriptor.width,
        descriptor.height,
      )) {
        throw const OriginalImageLimit();
      }
      return OriginalImage(
        bytes: bytes,
        width: descriptor.width,
        height: descriptor.height,
      );
    } finally {
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
