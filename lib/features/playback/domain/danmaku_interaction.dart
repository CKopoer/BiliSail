import '../../../domain/request_cancellation.dart';

typedef DanmakuTarget = ({String cid, String dmid, bool own});
typedef DanmakuLikes = ({int count, bool liked});

enum DanmakuWriteResult { accepted, duplicate, uncertain }

abstract interface class DanmakuInteractionRepository {
  bool get signedIn;

  Future<DanmakuLikes> likes(
    DanmakuTarget target,
    RequestCancellation cancellation,
  );
  Future<DanmakuWriteResult> setLiked(DanmakuTarget target, bool liked);
  Future<DanmakuWriteResult> report(
    DanmakuTarget target,
    int reason,
    String content,
  );
}
