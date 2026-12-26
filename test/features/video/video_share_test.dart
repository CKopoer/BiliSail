import 'dart:async';

import 'package:bilisail/core/platform/system_share.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/dynamic/application/dynamic_compose_choices.dart';
import 'package:bilisail/features/dynamic/domain/dynamic_draft.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/domain/message_repository.dart';
import 'package:bilisail/features/video/application/video_share_controller.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:bilisail/features/video/domain/video_share.dart';
import 'package:bilisail/features/video/presentation/video_share_dialog.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../messages/message_fakes.dart';

const _video = VideoShare(
  VideoDetail(
    summary: VideoSummary(
      id: VideoId('BV1234567890'),
      title: '测试视频',
      coverUrl: '',
      author: '视频作者',
      duration: Duration(minutes: 3),
    ),
    description: '',
    parts: [],
    aid: '78',
    authorMid: '12',
  ),
  page: 3,
  position: Duration(seconds: 67, milliseconds: 300),
);
const _two = UserId('2'), _three = UserId('3');

class _ShareFake implements VideoShareRepository {
  @override
  String accountScope = 'user:1';
  @override
  int sessionEpoch = 1;
  final calls = <String>[];
  final failures = <String, Exception>{};
  Completer<void>? pending;
  RequestCancellation? active;

  Future<void> _write(String action, RequestCancellation request) async {
    calls.add(action);
    active = request;
    await pending?.future;
    if (failures[action] case final error?) throw error;
  }

  @override
  Future<void> publish(String aid, String text, RequestCancellation request) =>
      _write('publish:$aid:$text', request);
  @override
  Future<void> sendCard(
    VideoShare video,
    UserId receiver,
    RequestCancellation request,
  ) => _write('card:$receiver', request);
  @override
  Future<void> sendNote(
    UserId receiver,
    String text,
    RequestCancellation request,
  ) => _write('note:$receiver:$text', request);
}

void main() {
  final provider = videoShareControllerProvider('78');
  late AuthFake auth;
  late _ShareFake repo;
  late MessageRepositoryFake inbox;
  late ProviderContainer container;
  late VideoShareController controller;
  late List<String> shared;

  setUp(() {
    auth = AuthFake();
    repo = _ShareFake();
    inbox = MessageRepositoryFake();
    shared = [];
    container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        videoShareRepositoryProvider.overrideWithValue(repo),
        messageRepositoryProvider.overrideWithValue(inbox),
        dynamicComposeMentionsProvider('新').overrideWith(
          (_) async => const [
            DynamicMention('4', '新好友'),
            DynamicMention('1', '自己'),
            DynamicMention('4', '新好友'),
          ],
        ),
        systemShareProvider.overrideWithValue((view, text) async {
          shared.add(text);
          return true;
        }),
      ],
    );
    container.listen(provider, (_, _) {});
    controller = container.read(provider.notifier);
  });
  tearDown(() async {
    container.dispose();
    await auth.stream.close();
  });

  test(
    'plain links keep the selected part and timed links use whole seconds',
    () {
      const base = 'https://www.bilibili.com/video/BV1234567890';
      expect(_video.link().toString(), '$base?p=3');
      expect(_video.link(timed: true).toString(), '$base?p=3&t=67');
      expect(VideoShare(_video.detail).link(timed: true).toString(), base);
      expect(_video.text, '测试视频 UP 主：视频作者 $base?p=3');
    },
  );
  test('recipients exclude self, system rows and duplicates without opening a thread', () async {
    inbox.entries = [
      conversation,
      conversation,
      const InboxEntry(
        id: '1:1',
        userId: UserId('1'),
        sessionType: 1,
        title: '自己',
        text: '',
      ),
      systemNotification,
      otherConversation,
    ];
    final items = await container.read(videoRecipientsProvider('').future);
    expect(items.map((user) => user.id), ['2', '3']);
    expect(inbox.threadRead, isNull);
    expect(inbox.marks, 0);
    final search = await container.read(videoRecipientsProvider('新').future);
    expect(search.single.id, '4');
  });
  test('partial failure retries only failed cards, never successful cards or notes', () async {
    repo.failures['card:3'] = const AppFailure(AppFailureKind.permission, '拒收');
    expect(
      await controller.send(_video, [_two, _two, _three], ' 附言 '),
      isFalse,
    );
    expect(repo.calls, ['card:2', 'note:2:附言', 'card:3']);
    repo.failures.clear();
    expect(await controller.send(_video, [_two, _three], '附言'), isTrue);
    expect(repo.calls, [
      'card:2',
      'note:2:附言',
      'card:3',
      'card:3',
      'note:3:附言',
    ]);
  });
  test('uncertain recipients require individual acknowledgement and failed notes never replay a card', () async {
    repo.failures['card:2'] = const UnknownWriteOutcome();
    repo.failures['note:3:附言'] = const UnknownWriteOutcome();
    await controller.send(_video, [_two, _three], '附言');
    expect(container.read(provider).results, {
      _two: ShareDelivery.uncertain,
      _three: ShareDelivery.noteUncertain,
    });
    repo.failures.clear();
    await controller.send(_video, [_two, _three], '附言');
    expect(repo.calls, ['card:2', 'card:3', 'note:3:附言']);
    controller.acknowledge(recipient: _two);
    await controller.send(_video, [_two, _three], '');
    expect(repo.calls, ['card:2', 'card:3', 'note:3:附言', 'card:2']);
  });
  test('one pending batch, account changes cancel remaining writes', () async {
    final pending = repo.pending = Completer<void>();
    final first = controller.send(_video, [_two, _three], '附言');
    expect(await controller.send(_video, [_two], ''), isFalse);
    repo.sessionEpoch++;
    auth.emit(const AuthState());
    await container.pump();
    expect(repo.active?.isCancelled, isTrue);
    pending.complete();
    expect(await first, isFalse);
    expect(repo.calls, ['card:2']);
    expect(container.read(provider).results, isEmpty);
  });
  test('dynamic share does not replay an unknown result', () async {
    repo.failures['publish:78:文案'] = const UnknownWriteOutcome();
    expect(await controller.publish(' 文案 '), isFalse);
    expect(await controller.publish('文案'), isFalse);
    expect(repo.calls, ['publish:78:文案']);
    controller.acknowledge();
    repo.failures.clear();
    expect(await controller.publish('文案'), isTrue);
  });

  Future<void> open(WidgetTester tester, double width) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 770);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showVideoShareDialog(
                  context,
                  ref,
                  _video,
                  onLogin: () {},
                  current: () => true,
                ),
                child: const Text('分享'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
  }

  for (final width in [360.0, 1024.0]) {
    testWidgets(
      'multi-select survives search and sends only on confirmation at $width',
      (tester) async {
        await open(tester, width);
        await tester.tap(find.text('分享至消息'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('测试会话'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '新');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.tap(find.text('新好友'));
        await tester.pumpAndSettle();
        expect(repo.calls, isEmpty);
        await tester.tap(find.text('发送（2）'));
        await tester.pumpAndSettle();
        expect(repo.calls, ['card:2', 'card:4']);
        expect(find.text('分享至消息'), findsNothing);
      },
    );
  }
  testWidgets(
    'opening the keyboard keeps focus and account change closes the picker',
    (tester) async {
      await open(tester, 360);
      await tester.tap(find.text('分享至消息'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '新');
      tester.view.viewInsets = const FakeViewPadding(bottom: 492);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('新好友'), findsOneWidget);
      auth.emit(const AuthState());
      await tester.pumpAndSettle();
      expect(find.text('分享至消息'), findsNothing);
      expect(repo.calls, isEmpty);
    },
  );
  testWidgets(
    'system handoff sends only the public title, author and part URL',
    (tester) async {
      await open(tester, 360);
      await tester.tap(find.text('分享到其他应用'));
      await tester.pumpAndSettle();
      expect(shared, [_video.text]);
      expect(repo.calls, isEmpty);
    },
  );
  testWidgets('dynamic publish needs a separate explicit action', (
    tester,
  ) async {
    await open(tester, 1024);
    await tester.tap(find.text('分享至动态'));
    await tester.pumpAndSettle();
    expect(repo.calls, isEmpty);
    await tester.enterText(find.byType(TextField), '文案');
    await tester.tap(find.text('发布动态'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['publish:78:文案']);
  });
}
