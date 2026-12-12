import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/dynamic_author_filter.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/feed/presentation/home_content.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/dynamic_author_fakes.dart';
import '../../support/primary_switch_app.dart';

void main() {
  for (final (width, scale) in [(646.0, 1.0), (320.0, 2.0), (1120.0, 1.0)]) {
    testWidgets('TV dynamic filters share one row at $width x $scale', (
      tester,
    ) async {
      // The 1080p TV viewport is 960×540 logical pixels. Subtract the
      // default 4% safe inset at each edge and the 52px workspace header.
      const availableHeight = 540 * .92 - 52;
      tester.view.physicalSize = Size(width, availableHeight);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = DynamicAuthorRepository();
      final channel = ValueNotifier(HomeChannel.dynamic);
      addTearDown(channel.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            homeRepositoryProvider.overrideWithValue(repository),
            feedRepositoryProvider.overrideWithValue(
              SwitchFeedRepository(covers: false),
            ),
          ],
          child: MaterialApp(
            builder: (context, child) => TelevisionScope(
              enabled: true,
              safeInsetPercent: 0,
              economy: false,
              chooseMode: null,
              offerMode: null,
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
            ),
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: channel,
                builder: (_, value, _) => FeedScreen(
                  channel: value,
                  isSignedIn: true,
                  onChannelChanged: (value) => channel.value = value,
                  channelGroups: const [
                    [HomeChannel.dynamic, HomeChannel.videoDynamic],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final trigger = find.byKey(const ValueKey('tv-dynamic-author'));
      final compose = find.byKey(const ValueKey('dynamic-compose'));
      expect(tester.getCenter(trigger).dy, tester.getCenter(compose).dy);
      expect(
        tester.getCenter(trigger).dy,
        tester.getCenter(find.byKey(const ValueKey('home-section-全部'))).dy,
      );
      expect(tester.getTopLeft(find.byType(HomeContent)).dy, 56);
      expect(find.byType(DynamicAuthorFilter), findsNothing);
      expect(tester.takeException(), isNull);
      if (width != 646) return;
      expect(find.text('全部 UP 主'), findsOneWidget);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(repository.feedCalls.single.authorId, const UserId('1'));
      channel.value = HomeChannel.videoDynamic;
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(HomeContent)).dy, 56);
      expect(compose, findsNothing);
      expect(repository.authorCalls, hasLength(1));
      expect(repository.feedCalls.last.authorId, const UserId('1'));
      final cards = find.byType(VideoCard);
      expect(
        tester.getTopLeft(cards.at(0)).dy,
        tester.getTopLeft(cards.at(2)).dy,
      );
      expect(
        tester.getTopLeft(cards.at(3)).dy,
        greaterThan(tester.getTopLeft(cards.at(0)).dy),
      );
      expect(
        tester.getBottomRight(cards.at(5)).dy,
        lessThanOrEqualTo(availableHeight),
      );
      final recent = find.byKey(const ValueKey('tv-dynamic-recent-3'));
      final update = find.descendant(
        of: recent,
        matching: find.byKey(const ValueKey('dynamic-author-update-indicator')),
      );
      expect(update, findsOneWidget);
      await tester.tap(recent);
      await tester.pumpAndSettle();
      expect(update, findsNothing);
      expect(repository.feedCalls.last.authorId, const UserId('3'));
      channel.value = HomeChannel.dynamic;
      await tester.pumpAndSettle();
      final selected = find.descendant(
        of: trigger,
        matching: find.text('UP 主 3'),
      );
      expect(selected, findsOneWidget);
      final button = Focus.of(tester.element(selected));
      button.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(button.hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
