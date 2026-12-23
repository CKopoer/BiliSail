import 'dart:async';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/video/application/video_actions_controller.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const target = (id: VideoId('BV1234567890'), aid: '42');
  late _Auth auth;
  late _Repository repo;
  late ProviderContainer container;
  late VideoActionsController controller;
  setUp(() async {
    auth = _Auth();
    repo = _Repository();
    container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        videoActionsRepositoryProvider.overrideWithValue(repo),
      ],
    );
    container.listen(videoActionsControllerProvider(target), (_, _) {});
    controller = container.read(
      videoActionsControllerProvider(target).notifier,
    );
    await Future<void>.delayed(Duration.zero);
  });
  tearDown(() {
    container.dispose();
    auth.stream.close();
  });
  VideoActionsState state() =>
      container.read(videoActionsControllerProvider(target));
  test(
    'triple adds the acknowledged increment and keeps prior actions',
    () async {
      repo.value = const VideoInteraction(liked: true, coins: 1);
      await controller.refresh();
      repo.tripleResult = (liked: false, coinsAdded: 1, favorited: true);
      expect(await controller.triple(limit: 2), isTrue);
      expect(state().interaction.coins, 2);
      expect(state().message, '三连成功');
      expect(await controller.triple(limit: 2), isFalse);
      expect(repo.writes, 1);
    },
  );

  test('triple can complete like and favorite at the coin limit', () async {
    repo.value = const VideoInteraction(coins: 2);
    await controller.refresh();
    repo.tripleResult = (liked: true, coinsAdded: 0, favorited: true);
    expect(await controller.triple(limit: 2), isTrue);
    expect(state().interaction.coins, 2);
    expect(state().message, '三连成功');
    expect(await controller.triple(limit: 2), isFalse);
    expect(repo.writes, 1);
  });

  test(
    'a partial triple keeps confirmed actions and identifies the missing one',
    () async {
      repo.tripleResult = (liked: true, coinsAdded: 0, favorited: true);
      expect(await controller.triple(limit: 1), isFalse);
      expect(state().interaction.liked, isTrue);
      expect(state().interaction.coins, 0);
      expect(state().interaction.favorited, isTrue);
      expect(state().message, '投币未完成');
      expect(state().busy, isFalse);
      expect(repo.writes, 1);
      repo.tripleResult = (liked: false, coinsAdded: 1, favorited: false);
      expect(await controller.triple(limit: 1), isTrue);
      expect(state().interaction.coins, 1);
      expect(repo.writes, 2);
    },
  );

  test('unknown and inconsistent triples block both coin paths until a successful read', () async {
    for (final error in [const UnknownWriteOutcome(), null]) {
      repo.failure = error;
      final writes = repo.writes;
      expect(await controller.triple(limit: 1), isFalse);
      expect(state().uncertain, contains('coin'));
      expect(state().interaction.hasTriple, isFalse);
      repo.readFailure = const AppFailure(AppFailureKind.network, '离线');
      await controller.refresh();
      expect(await controller.triple(limit: 1), isFalse);
      expect(await controller.coin(1, limit: 1), isFalse);
      expect(repo.writes, writes + 1);
      repo.readFailure = null;
      await controller.refresh();
      expect(state().uncertain, isEmpty);
    }
  });

  test(
    'triple is exclusive and a late result cannot change the next account',
    () async {
      repo.pending = Completer<void>();
      final result = controller.triple(limit: 2);
      expect(await controller.triple(limit: 2), isFalse);
      expect(await controller.toggleLike(), isFalse);
      expect(await controller.coin(1, limit: 2), isFalse);
      expect(await controller.favorite(const [], {'1'}), isFalse);
      expect(repo.writes, 1);
      repo.scope = 'user:2';
      auth.emit(const AuthState(status: AuthStatus.signedIn, mid: '2'));
      await Future<void>.delayed(Duration.zero);
      repo.pending!.complete();
      expect(await result, isFalse);
      expect(state().interaction.hasTriple, isFalse);
      expect(state().message, isNull);
    },
  );

  test('account change rejects late refresh response', () async {
    repo.readPending = Completer<VideoInteraction>();
    final read = controller.refresh();
    repo.scope = 'guest';
    auth.emit(const AuthState());
    await Future<void>.delayed(Duration.zero);
    repo.readPending!.complete(const VideoInteraction(liked: true, coins: 2));
    await read;
    expect(state().signedIn, false);
    expect(state().interaction.liked, false);
    expect(state().interaction.coins, 0);
  });
  test('cancelled refresh clears loading without an error toast', () async {
    repo.readFailure = const AppFailure(AppFailureKind.cancelled, '请求已取消');
    await controller.refresh();
    expect(state().loading, false);
    expect(state().message, isNull);
  });
  test(
    'busy prevents duplicate writes and successful result updates state',
    () async {
      repo.pending = Completer<void>();
      final first = controller.toggleLike();
      expect(state().busy, true);
      expect(await controller.toggleLike(), false);
      expect(repo.writes, 1);
      repo.pending!.complete();
      expect(await first, true);
      expect(state().interaction.liked, true);
      expect(state().busy, false);
    },
  );
  test(
    'uncertain coin write requires a successful read before another submission',
    () async {
      repo.failure = const UnknownWriteOutcome();
      expect(await controller.coin(1, limit: 2), false);
      expect(state().uncertain, contains('coin'));
      expect(await controller.triple(limit: 2), isFalse);
      expect(await controller.coin(1, limit: 2), false);
      expect(repo.writes, 1);
      repo.failure = null;
      repo.value = const VideoInteraction(coins: 1);
      await controller.refresh();
      expect(state().interaction.coins, 1);
      expect(state().uncertain, isEmpty);
      expect(await controller.coin(1, limit: 2), true);
      expect(repo.writes, 2);
    },
  );
  test(
    'danmaku retries need explicit acknowledgement and a new send',
    () async {
      repo.failure = const UnknownWriteOutcome();
      expect(
        await controller.send('8', '测试', Duration.zero, 1, 0xffffff),
        false,
      );
      repo.failure = null;
      await controller.refresh();
      expect(state().uncertain, contains('send'));
      expect(
        await controller.send('8', '测试', Duration.zero, 1, 0xffffff),
        false,
      );
      expect(repo.writes, 1);
      controller.acknowledgeDanmaku();
      expect(state().uncertain, isEmpty);
      expect(repo.writes, 1);
      expect(
        await controller.send('8', '测试', Duration.zero, 1, 0xffffff),
        true,
      );
      expect(repo.writes, 2);
    },
  );
  test('unknown like and favorite writes allow a new user action', () async {
    for (final write in [
      controller.toggleLike,
      () => controller.favorite(const [], {'42'}),
    ]) {
      repo.failure = const UnknownWriteOutcome();
      expect(await write(), false);
      expect(state().uncertain, isEmpty);
      repo.failure = null;
      expect(await write(), true);
    }
    expect(repo.writes, 4);
  });
  test('watch later allows another click after an unknown outcome', () async {
    repo.failure = const UnknownWriteOutcome();
    expect(await controller.watchLater(), false);
    expect(state().watchLaterAdded, false);
    expect(state().uncertain, isNot(contains('watchLater')));
    expect(repo.writes, 1);

    repo.failure = null;
    expect(await controller.watchLater(), true);
    expect(state().watchLaterAdded, true);
    expect(repo.writes, 2);
  });
  test('account change rejects late successful write', () async {
    repo.pending = Completer<void>();
    final first = controller.toggleLike();
    repo.scope = 'user:2';
    auth.emit(const AuthState(status: AuthStatus.signedIn, mid: '2'));
    await Future<void>.delayed(Duration.zero);
    repo.pending!.complete();
    expect(await first, false);
    expect(state().interaction.liked, false);
    expect(state().message, isNull);
  });
  test('guest cannot submit any mutation', () async {
    auth.emit(const AuthState());
    await Future<void>.delayed(Duration.zero);
    expect(await controller.watchLater(), false);
    expect(await controller.triple(limit: 2), false);
    expect(await controller.toggleLike(), false);
    expect(repo.writes, 0);
  });
  test(
    'cancelled write does not claim success or leave actions busy',
    () async {
      repo.failure = const AppFailure(AppFailureKind.cancelled, '请求已取消');
      expect(await controller.watchLater(), false);
      expect(state().message, isNull);
      expect(state().watchLaterAdded, false);
      expect(state().busy, false);
    },
  );
}

final class _Auth implements AuthRepository {
  final stream = StreamController<AuthState>.broadcast(sync: true);
  AuthState value = const AuthState(status: AuthStatus.signedIn, mid: '1');
  void emit(AuthState next) {
    value = next;
    stream.add(next);
  }

  @override
  AuthState get current => value;
  @override
  Stream<AuthState> get changes => stream.stream;
  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn() async {}
  @override
  void cancelSignIn() {}
  @override
  Future<void> signOut() async => emit(const AuthState());
}

final class _Repository implements VideoActionsRepository {
  String scope = 'user:1';
  int writes = 0;
  Object? failure;
  Completer<void>? pending;
  VideoInteraction value = const VideoInteraction();
  VideoTripleResult tripleResult = (
    liked: true,
    coinsAdded: 2,
    favorited: true,
  );
  Completer<VideoInteraction>? readPending;
  Object? readFailure;
  @override
  String get accountScope => scope;
  Future<void> write() async {
    writes++;
    if (failure case final Object error) throw error;
    await pending?.future;
  }

  @override
  Future<VideoInteraction> load(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) async {
    if (readFailure case final Object e) throw e;
    return readPending == null ? value : await readPending!.future;
  }

  @override
  Future<List<FavoriteFolder>> folders(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) async => const [];
  @override
  Future<void> like(
    VideoActionTarget target,
    bool liked,
    RequestCancellation cancellation,
  ) => write();
  @override
  Future<VideoTripleResult> triple(
    VideoActionTarget target,
    RequestCancellation cancellation, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) async {
    await write();
    return tripleResult;
  }

  @override
  Future<void> coin(
    VideoActionTarget target,
    int count,
    RequestCancellation cancellation, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) => write();
  @override
  Future<void> favorite(
    VideoActionTarget target,
    List<String> add,
    List<String> remove,
    RequestCancellation cancellation,
  ) => write();
  @override
  Future<void> watchLater(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) => write();
  @override
  Future<String?> sendDanmaku(
    VideoActionTarget target,
    String cid,
    String message,
    Duration position,
    int mode,
    int color,
    RequestCancellation cancellation, {
    bool colorful = false,
  }) async {
    await write();
    return '9007199254740993';
  }
}
