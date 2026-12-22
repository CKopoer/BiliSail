import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/recommendation_source.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../auth/application/auth_controller.dart';
import '../../feed/domain/feed_repository.dart';
import '../domain/video_actions_repository.dart';

final videoActionsRepositoryProvider = Provider<VideoActionsRepository>(
  (ref) => throw UnimplementedError('VideoActionsRepository'),
);
final videoFeedbackRepositoryProvider = Provider<VideoFeedbackRepository>(
  (ref) => throw UnimplementedError('VideoFeedbackRepository'),
);
final videoActionsControllerProvider = NotifierProvider.autoDispose
    .family<VideoActionsController, VideoActionsState, VideoActionTarget>(
      VideoActionsController.new,
    );

final class VideoActionsState {
  const VideoActionsState({
    this.interaction = const VideoInteraction(),
    this.initialInteraction,
    this.loading = false,
    this.loaded = false,
    this.signedIn = false,
    this.busy = false,
    this.watchLaterAdded = false,
    this.rejected,
    this.message,
    this.uncertain = const {},
  });
  final VideoInteraction interaction;
  final VideoInteraction? initialInteraction;
  final bool loading, loaded, signedIn, busy, watchLaterAdded;
  final String? message;
  final Set<String> uncertain;
  final RecommendationFeedback? rejected;

  int remainingCoins(int limit) => (limit - interaction.coins).clamp(0, limit);

  VideoActionsState copyWith({
    VideoInteraction? interaction,
    VideoInteraction? initialInteraction,
    bool? loading,
    bool? loaded,
    bool? busy,
    bool? watchLaterAdded,
    RecommendationFeedback? rejected,
    bool undoFeedback = false,
    String? message,
    Set<String>? uncertain,
  }) => VideoActionsState(
    interaction: interaction ?? this.interaction,
    initialInteraction: initialInteraction ?? this.initialInteraction,
    loading: loading ?? this.loading,
    loaded: loaded ?? this.loaded,
    signedIn: signedIn,
    busy: busy ?? this.busy,
    watchLaterAdded: watchLaterAdded ?? this.watchLaterAdded,
    rejected: undoFeedback ? null : rejected ?? this.rejected,
    message: message,
    uncertain: uncertain ?? this.uncertain,
  );
}

class VideoActionsController extends Notifier<VideoActionsState> {
  VideoActionsController(this.target);
  final VideoActionTarget target;
  RequestCancellation _cancellation = RequestCancellation();
  int _generation = 0;
  @override
  VideoActionsState build() {
    final auth = ref.watch(authControllerProvider);
    _cancellation.cancel();
    _cancellation = RequestCancellation();
    ++_generation;
    ref.onDispose(() {
      ++_generation;
      _cancellation.cancel();
    });
    if (auth.isSignedIn) Future<void>.microtask(refresh);
    return VideoActionsState(
      signedIn: auth.isSignedIn,
      loading: auth.isSignedIn,
    );
  }

  bool _current(int generation, String scope) =>
      ref.mounted &&
      generation == _generation &&
      ref.read(videoActionsRepositoryProvider).accountScope == scope;
  Future<void> refresh() async {
    if (!ref.mounted || !state.signedIn || state.busy) return;
    final generation = ++_generation;
    _cancellation.cancel();
    _cancellation = RequestCancellation();
    final repo = ref.read(videoActionsRepositoryProvider);
    final scope = repo.accountScope;
    state = state.copyWith(loading: true);
    try {
      final value = await repo.load(target, _cancellation);
      if (!_current(generation, scope)) return;
      // This read can confirm the coin count but cannot confirm a sent danmaku.
      state = state.copyWith(
        interaction: value,
        initialInteraction: state.initialInteraction ?? value,
        loading: false,
        loaded: true,
        uncertain: Set.unmodifiable(state.uncertain.where((a) => a == 'send')),
      );
    } catch (e) {
      if (!_current(generation, scope)) return;
      if (_cancelled(e)) {
        state = state.copyWith(loading: false);
        return;
      }
      state = state.copyWith(loading: false, message: _message(e));
    }
  }

  Future<List<FavoriteFolder>> folders() {
    if (!state.signedIn) {
      throw const AppFailure(AppFailureKind.authentication, '请先登录');
    }
    return ref
        .read(videoActionsRepositoryProvider)
        .folders(target, _cancellation);
  }

  Future<bool> _perform(
    String action,
    Future<void> Function(VideoActionsRepository, RequestCancellation)
    operation,
    VideoActionsState Function(VideoActionsState) success, {
    RequestCancellation? lifetime,
  }) async {
    if (!state.signedIn || state.busy || state.uncertain.contains(action)) {
      return false;
    }
    final repo = ref.read(videoActionsRepositoryProvider);
    final scope = repo.accountScope;
    final generation = ++_generation;
    _cancellation.cancel();
    _cancellation = RequestCancellation();
    final detach = lifetime?.onCancel(_cancellation.cancel);
    state = state.copyWith(busy: true, loading: false);
    try {
      await operation(repo, _cancellation);
      if (!_current(generation, scope)) return false;
      final updated = success(state);
      state = updated.copyWith(busy: false, message: updated.message ?? '操作成功');
      return true;
    } catch (e) {
      if (!_current(generation, scope)) return false;
      if (_cancelled(e)) {
        state = state.copyWith(busy: false, loading: false);
        return false;
      }
      final unknown = e is UnknownWriteOutcome;
      state = state.copyWith(
        busy: false,
        message: unknown
            ? action == 'watchLater'
                  ? '添加结果暂时无法确认，可刷新稍后再看列表核对或重试'
                  : '结果暂时无法确认，未自动重试。请核对状态后再操作。'
            : _message(e),
        uncertain: unknown && (action == 'coin' || action == 'send')
            ? Set.unmodifiable({...state.uncertain, action})
            : state.uncertain,
      );
      return false;
    } finally {
      detach?.call();
    }
  }

  Future<bool> toggleLike() {
    if (!state.loaded) return Future.value(false);
    final liked = !state.interaction.liked;
    return _perform(
      'like',
      (r, c) => r.like(target, liked, c),
      (s) => s.copyWith(interaction: s.interaction.copyWith(liked: liked)),
    );
  }

  Future<bool> triple({
    required int limit,
    VideoCoinCaptchaSolver? solveCaptcha,
    RequestCancellation? lifetime,
  }) async {
    final before = state.interaction;
    if (!state.loaded || state.loading || before.hasTriple) return false;
    late VideoTripleResult result;
    // A triple and a standalone coin submission share the same uncertainty
    // guard. Only a successful relation read can unlock either write.
    final acknowledged = await _perform(
      'coin',
      (repo, cancellation) async {
        result = await repo.triple(
          target,
          cancellation,
          solveCaptcha: solveCaptcha,
        );
        if (result.coinsAdded < 0 || before.coins + result.coinsAdded > limit) {
          throw const UnknownWriteOutcome();
        }
      },
      (s) {
        final after = VideoInteraction(
          liked: before.liked || result.liked,
          coins: before.coins + result.coinsAdded,
          favorited: before.favorited || result.favorited,
        );
        final missing = [
          if (!after.liked) '点赞',
          if (after.coins == 0) '投币',
          if (!after.favorited) '收藏',
        ];
        return s.copyWith(
          interaction: after,
          message: after.hasTriple ? '三连成功' : '${missing.join('、')}未完成',
        );
      },
      lifetime: lifetime,
    );
    return acknowledged && state.interaction.hasTriple;
  }

  Future<bool> coin(
    int count, {
    required int limit,
    VideoCoinCaptchaSolver? solveCaptcha,
    RequestCancellation? lifetime,
  }) {
    if (!state.loaded || count < 1 || count > state.remainingCoins(limit)) {
      return Future.value(false);
    }
    return _perform(
      'coin',
      (r, c) => r.coin(target, count, c, solveCaptcha: solveCaptcha),
      (s) => s.copyWith(
        interaction: s.interaction.copyWith(coins: s.interaction.coins + count),
      ),
      lifetime: lifetime,
    );
  }

  Future<bool> favorite(List<FavoriteFolder> folders, Set<String> selected) {
    final initial = folders
        .where((f) => f.containsVideo)
        .map((f) => f.id)
        .toSet();
    return _perform(
      'favorite',
      (r, c) => r.favorite(
        target,
        selected.difference(initial).toList(),
        initial.difference(selected).toList(),
        c,
      ),
      (s) => s.copyWith(
        interaction: s.interaction.copyWith(favorited: selected.isNotEmpty),
      ),
    );
  }

  Future<bool> watchLater() => _perform(
    'watchLater',
    (r, c) => r.watchLater(target, c),
    (s) => s.copyWith(watchLaterAdded: true),
  );

  Future<RecommendationFeedback> feedbackOptions({
    required String ownerMid,
    required String trackId,
    required String fromSpmid,
    required bool story,
    RecommendationFeedback? card,
    required RequestCancellation cancellation,
  }) {
    final matching = card?.aid == target.aid ? card : null;
    if (matching != null && matching.source == RecommendationSource.desktop) {
      return Future.value(matching);
    }
    return ref
        .read(videoFeedbackRepositoryProvider)
        .videoFeedback(
          aid: target.aid,
          ownerMid: ownerMid,
          trackId: matching?.trackId ?? trackId,
          story: story,
          storyCard: matching,
          fromSpmid: fromSpmid,
          cancellation: cancellation,
        );
  }

  Future<bool> submitFeedback(
    RecommendationFeedback feedback, {
    required bool undo,
    required RequestCancellation lifetime,
  }) {
    if (target.aid != feedback.aid ||
        (undo ? state.rejected != feedback : state.rejected != null)) {
      return Future.value(false);
    }
    final repository = ref.read(videoFeedbackRepositoryProvider);
    return _perform(
      'feedback',
      (_, cancellation) => undo
          ? repository.undoRecommendationFeedback(
              feedback,
              cancellation: cancellation,
            )
          : repository.rejectRecommendation(
              feedback,
              cancellation: cancellation,
            ),
      (s) => s.copyWith(rejected: feedback, undoFeedback: undo),
      lifetime: lifetime,
    );
  }

  void acknowledgeDanmaku() {
    if (state.busy || !state.uncertain.contains('send')) return;
    state = state.copyWith(
      uncertain: Set.unmodifiable(state.uncertain.where((a) => a != 'send')),
    );
  }

  Future<bool> send(
    String cid,
    String message,
    Duration position,
    int mode,
    int color, {
    bool colorful = false,
    void Function(String? id)? onSent,
  }) async {
    if (colorful && !ref.read(authControllerProvider).isVip) {
      state = state.copyWith(message: '会员彩色弹幕需要有效的大会员权益');
      return false;
    }
    String? id;
    final success = await _perform('send', (r, c) async {
      id = await r.sendDanmaku(
        target,
        cid,
        message,
        position,
        mode,
        color,
        c,
        colorful: colorful,
      );
    }, (s) => s);
    if (success) onSent?.call(id);
    return success;
  }

  static bool _cancelled(Object e) =>
      e is AppFailure && e.kind == AppFailureKind.cancelled;
  static String _message(Object e) =>
      e is AppFailure ? e.message : '操作失败，请稍后重试';
}
