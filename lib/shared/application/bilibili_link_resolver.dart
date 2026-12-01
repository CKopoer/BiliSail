import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/bilibili_link.dart';
import '../../domain/bilibili_video_reference.dart';
import '../../domain/request_cancellation.dart';

abstract interface class BilibiliLinkRepository {
  Future<String?> resolve(Uri uri, {required RequestCancellation cancellation});
}

final bilibiliLinkRepositoryProvider = Provider<BilibiliLinkRepository?>(
  (ref) => null,
);

final bilibiliLinkResolverProvider = Provider<BilibiliLinkResolver>(
  (ref) => BilibiliLinkResolver(() => ref.read(bilibiliLinkRepositoryProvider)),
);

final class BilibiliLinkResolver {
  BilibiliLinkResolver(this._repository);
  final BilibiliLinkRepository? Function() _repository;

  Future<String?> resolve(Uri uri, RequestCancellation cancellation) async {
    if (cancellation.isCancelled) return null;
    final location = bilibiliWorkspaceLocation(uri);
    if (location != null) return location;
    if (parseBilibiliVideoReference(uri)?.aid == null &&
        !isBilibiliShortLink(uri)) {
      return null;
    }
    return _repository()?.resolve(uri, cancellation: cancellation);
  }
}
