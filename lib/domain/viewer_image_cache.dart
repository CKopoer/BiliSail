import 'original_image.dart';

typedef ImageViewerPreview = ({OriginalImage image, bool isOriginal});

/// A viewer keeps its own album. A smaller, session-scoped cache can also
/// retain public images across routes. Neither stores URLs or bytes on disk.
final class ViewerImageCache {
  ViewerImageCache({required this.maxBytes, this.frameCost, this.onEvict});

  final int maxBytes;
  final int Function(OriginalImage)? frameCost;
  final void Function(OriginalImage)? onEvict;
  final _entries = <Uri, ImageViewerPreview>{};
  int _bytes = 0;
  bool _closed = false;
  bool get isClosed => _closed;

  int _cost(OriginalImage image) =>
      image.bytes.lengthInBytes + (frameCost?.call(image) ?? 0);

  ImageViewerPreview? lookup(Uri source) {
    final entry = _entries.remove(source);
    if (entry != null) _entries[source] = entry;
    return entry;
  }

  bool contains(OriginalImage image) =>
      _entries.values.any((entry) => identical(entry.image, image));

  void put(Uri source, ImageViewerPreview entry) {
    if (_closed) return;
    final cost = _cost(entry.image);
    if (cost > maxBytes) return;
    final old = lookup(source);
    if (old != null) {
      if (old == entry || (old.isOriginal && !entry.isOriginal)) return;
      _remove(source);
    }
    while (_bytes + cost > maxBytes || _entries.length >= 64) {
      _remove(_entries.keys.first);
    }
    _entries[source] = entry;
    _bytes += cost;
  }

  void _remove(Uri source) {
    final removed = _entries.remove(source);
    if (removed == null) return;
    _bytes -= _cost(removed.image);
    onEvict?.call(removed.image);
  }

  // Old routes may still hold this handle when the account or policy changes.
  void close() {
    _closed = true;
    for (final entry in _entries.values) {
      onEvict?.call(entry.image);
    }
    _entries.clear();
    _bytes = 0;
  }
}
