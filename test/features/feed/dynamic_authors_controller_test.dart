import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/feed/application/dynamic_authors_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/dynamic_author.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/dynamic_author_fakes.dart';

const query = (
  channel: HomeChannel.dynamic,
  section: '全部',
  scope: 'user:7',
  folderId: null,
);

void main() {
  late DynamicAuthorRepository repository;
  late ProviderContainer container;
  final provider = dynamicAuthorsProvider('user:7');
  setUp(() {
    repository = DynamicAuthorRepository()..deferAuthors = true;
    container = ProviderContainer(
      overrides: [homeRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    container.listen(provider, (_, _) {});
  });

  Future<void> settle() => Future<void>.delayed(Duration.zero);
  Future<void> first({bool more = true}) async {
    await settle();
    repository.authorCalls.last.result.complete(
      DynamicAuthorPage(
        [author(3), author(1)],
        hasMore: more,
        nextCursor: more ? 'first' : null,
      ),
    );
    await settle();
  }

  test(
    'recent-update order, deduplication, selection and pagination are shared',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      controller.select(const UserId('1'));
      final load = controller.loadMore();
      expect(repository.authorCalls.last.cursor, 'first');
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(1), author(2)], hasMore: false),
      );
      await load;
      expect(container.read(provider).items.map((item) => item.id.value), [
        '3',
        '1',
        '2',
      ]);
      expect(container.read(provider).selected?.id, const UserId('1'));
      controller.select(const UserId('999'));
      expect(container.read(provider).selected?.id, const UserId('1'));
      controller.select(null);
      expect(container.read(provider).selected, isNull);
    },
  );

  test(
    'refresh keeps explicit selection and ignores an older response',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      controller.select(const UserId('1'));
      final old = controller.loadMore();
      final stale = repository.authorCalls.last;
      final refresh = controller.refresh();
      expect(stale.cancellation.isCancelled, isTrue);
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(4)], hasMore: false),
      );
      await refresh;
      stale.result.complete(DynamicAuthorPage([author(8)], hasMore: false));
      await old;
      expect(container.read(provider).items.single.id, const UserId('4'));
      expect(container.read(provider).selected?.id, const UserId('1'));
    },
  );

  test(
    'click clears an update across overlapping pages and reselection',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      const id = UserId('1');
      final page = controller.loadMore();
      controller.select(id);
      expect(container.read(provider).selected?.hasUpdate, isFalse);
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(1), author(5)], hasMore: false),
      );
      await page;
      controller.select(null);
      final items = container.read(provider).items;
      expect(items.map((item) => item.id.value), ['3', '1', '5']);
      expect(items.map((item) => item.hasUpdate), [true, false, true]);
      controller.select(id);
      expect(container.read(provider).selected?.hasUpdate, isFalse);
    },
  );

  test(
    'click wins against an in-flight refresh and can clear a new update',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      const id = UserId('1');
      for (final clickDuringRefresh in [true, false]) {
        final refresh = controller.refresh();
        if (clickDuringRefresh) controller.select(id);
        repository.authorCalls.last.result.complete(
          DynamicAuthorPage([author(1), author(3)], hasMore: false),
        );
        await refresh;
        expect(
          container.read(provider).selected?.hasUpdate,
          !clickDuringRefresh,
        );
      }
      controller.select(id);
      expect(container.read(provider).selected?.hasUpdate, isFalse);
      expect(container.read(provider).items.first.hasUpdate, isFalse);
      expect(container.read(provider).items.last.hasUpdate, isTrue);
    },
  );

  for (final cursor in ['first', 'second']) {
    test('rejects stalled cursors or duplicate-only pages ($cursor)', () async {
      await first();
      final load = container.read(provider.notifier).loadMore();
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(1)], hasMore: true, nextCursor: cursor),
      );
      await load;
      expect(container.read(provider).error, isA<AppFailure>());
      expect(container.read(provider).items, hasLength(2));
      final retry = container.read(provider.notifier).loadMore();
      expect(repository.authorCalls.last.cursor, 'first');
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(2)], hasMore: false),
      );
      await retry;
      expect(container.read(provider).error, isNull);
    });
  }

  test(
    'retry after a failed refresh replaces the old directory order',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      final refresh = controller.refresh();
      repository.authorCalls.last.result.completeError(
        const AppFailure(AppFailureKind.network, '暂时无法连接'),
      );
      await refresh;
      expect(container.read(provider).items, hasLength(2));
      final retry = controller.loadMore();
      expect(repository.authorCalls.last.cursor, isNull);
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(2)], hasMore: false),
      );
      await retry;
      expect(container.read(provider).items.single.id, const UserId('2'));
    },
  );

  test(
    'switching restores independent cursors, selection and read markers',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      expect(repository.authorCalls.single.source, DynamicAuthorSource.recent);
      final following = controller.setSource(DynamicAuthorSource.following);
      final call = repository.authorCalls.last;
      expect(call.source, DynamicAuthorSource.following);
      expect(call.cursor, isNull);
      expect(container.read(provider).items, isEmpty);
      call.result.complete(
        DynamicAuthorPage(
          [author(1).withoutUpdate(), author(4)],
          hasMore: true,
          nextCursor: '2',
        ),
      );
      await following;
      controller.select(const UserId('1'));
      await controller.setSource(DynamicAuthorSource.recent);
      final recent = container.read(provider);
      expect(recent.items.map((e) => e.id.value), ['3', '1']);
      expect(recent.items.map((e) => e.hasUpdate), [true, false]);
      expect(recent.selected?.id, const UserId('1'));
      expect(repository.authorCalls, hasLength(2));
      final more = controller.loadMore();
      final pending = repository.authorCalls.last;
      expect(pending.cursor, 'first');
      await controller.setSource(DynamicAuthorSource.following);
      expect(pending.cancellation.isCancelled, isTrue);
      pending.result.complete(DynamicAuthorPage([author(7)], hasMore: false));
      await more;
      expect(container.read(provider).items.map((e) => e.id.value), ['1', '4']);
      final next = controller.loadMore();
      expect(repository.authorCalls.last.cursor, '2');
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(4), author(6)], hasMore: false),
      );
      await next;
      expect(container.read(provider).items.map((e) => e.id.value), [
        '1',
        '4',
        '6',
      ]);
    },
  );

  test(
    'a cancelled first page can be reopened and empty results are cached',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      final old = controller.setSource(DynamicAuthorSource.following);
      final stale = repository.authorCalls.last;
      await controller.setSource(DynamicAuthorSource.recent);
      expect(stale.cancellation.isCancelled, isTrue);
      final fresh = controller.setSource(DynamicAuthorSource.following);
      repository.authorCalls.last.result.complete(
        const DynamicAuthorPage([], hasMore: false),
      );
      await fresh;
      stale.result.complete(DynamicAuthorPage([author(7)], hasMore: false));
      await old;
      await controller.setSource(DynamicAuthorSource.recent);
      await controller.setSource(DynamicAuthorSource.following);
      expect(repository.authorCalls, hasLength(3));
      expect(container.read(provider).items, isEmpty);
      expect(container.read(provider).loading, isFalse);
    },
  );

  test(
    'following continues past 500 and preserves a failed page for retry',
    () async {
      await first();
      final controller = container.read(provider.notifier);
      final following = controller.setSource(DynamicAuthorSource.following);
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage(
          [for (var i = 1; i <= 510; i++) author(i)],
          hasMore: true,
          nextCursor: '18',
        ),
      );
      await following;
      final more = controller.loadMore();
      repository.authorCalls.last.result.completeError(
        const AppFailure(AppFailureKind.network, '暂时无法连接'),
      );
      await more;
      await controller.setSource(DynamicAuthorSource.recent);
      expect(container.read(provider).error, isNull);
      await controller.setSource(DynamicAuthorSource.following);
      expect(container.read(provider).error, isA<AppFailure>());
      expect(container.read(provider).items, hasLength(510));
      final retry = controller.loadMore();
      expect(repository.authorCalls.last.cursor, '18');
      repository.authorCalls.last.result.complete(
        DynamicAuthorPage([author(510), author(511)], hasMore: false),
      );
      await retry;
      expect(container.read(provider).items, hasLength(511));
      expect(container.read(provider).hasMore, isFalse);
    },
  );

  test('recent author cache is bounded', () async {
    await settle();
    repository.authorCalls.single.result.complete(
      DynamicAuthorPage(
        [for (var i = 1; i <= 600; i++) author(i)],
        hasMore: true,
        nextCursor: 'next',
      ),
    );
    await settle();
    expect(
      container.read(provider).items,
      hasLength(DynamicAuthorsController.maxAuthors),
    );
    expect(container.read(provider).hasMore, isFalse);
  });

  test('account changes and disposal discard pending author reads', () async {
    await settle();
    final pending = repository.authorCalls.single;
    repository.scope = 'user:8';
    pending.result.complete(DynamicAuthorPage([author(1)], hasMore: false));
    await settle();
    expect(container.read(provider).items, isEmpty);
    // A replacement account has its own selection and cancellation owner.
    final next = dynamicAuthorsProvider('user:8');
    final subscription = container.listen(next, (_, _) {});
    await settle();
    final replacement = repository.authorCalls.last;
    subscription.close();
    await container.pump();
    expect(replacement.cancellation.isCancelled, isTrue);
    replacement.result.complete(DynamicAuthorPage([author(2)], hasMore: false));
    await settle();
  });

  test(
    'filtered feeds keep per-author cursors and discard disposed responses',
    () async {
      repository.deferFeeds = true;
      final firstProvider = dynamicAuthorFeedProvider((
        query: query,
        authorId: const UserId('1'),
      ));
      final firstSubscription = container.listen(firstProvider, (_, _) {});
      await settle();
      final firstCall = repository.feedCalls.single;
      firstCall.result.complete(
        const HomePage([], hasMore: true, nextCursor: 'author-one'),
      );
      await settle();
      final page = container.read(firstProvider.notifier).loadMore();
      final pending = repository.feedCalls.last;
      expect(pending.cursor, 'author-one');
      firstSubscription.close();
      await container.pump();
      expect(pending.cancellation.isCancelled, isTrue);
      final secondProvider = dynamicAuthorFeedProvider((
        query: query,
        authorId: const UserId('2'),
      ));
      container.listen(secondProvider, (_, _) {});
      await settle();
      final secondCall = repository.feedCalls.last;
      expect(secondCall.authorId, const UserId('2'));
      expect(secondCall.cursor, isNull);
      secondCall.result.complete(repository.content(query, const UserId('2')));
      await settle();
      pending.result.complete(repository.content(query, const UserId('1')));
      await page;
      expect(
        container.read(secondProvider).items.requireValue.first.title,
        '筛选 2 视频 1',
      );
    },
  );
}
