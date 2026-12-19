import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/app/shell.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/presentation/messages_screen.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'message_fakes.dart';

void main() {
  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'message actions follow the workspace layout and preserve back in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 850);
        tester.view.display.size = const Size(1280, 850);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.display.resetSize);
        final auth = AuthFake();
        addTearDown(auth.stream.close);
        final repo = MessageRepositoryFake();
        final scale = ValueNotifier(1.0);
        addTearDown(scale.dispose);
        final router = GoRouter(
          routes: [
            ShellRoute(
              builder: (context, state, child) => BiliAppShell(
                location: state.uri.toString(),
                navigationMode: mode,
                wideTabAlignment: WideTabAlignment.center,
                pageBuilder: (_, tab) => tab.isMessages
                    ? const MessagesScreen()
                    : const Center(child: Text('原来的页面')),
                child: child,
              ),
              routes: [
                for (final path in ['/', '/messages'])
                  GoRoute(
                    path: path,
                    builder: (_, _) => const SizedBox.shrink(),
                  ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(auth),
              messageRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              builder: (context, child) => ValueListenableBuilder<double>(
                valueListenable: scale,
                builder: (context, value, _) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(value)),
                  child: child!,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        router.go('/messages');
        await tester.pumpAndSettle();
        final fans = findMaterialTooltip('新增粉丝');
        final readAll = findMaterialTooltip('已加载私信一键已读');
        final more = findMaterialTooltip('更多消息操作');
        final title = find.descendant(
          of: find.byType(MessagesScreen),
          matching: find.text('我的消息'),
        );
        final back = find.byKey(const ValueKey('workspace-back'));
        final header = find.byKey(
          const ValueKey('workspace-integrated-header'),
        );
        final heading = find.byKey(const ValueKey('workspace-page-title'));
        final sidebar = find.byKey(const ValueKey('message-sidebar'));
        final strip = find.byKey(const ValueKey('message-section-strip'));
        final screen = tester.element(find.byType(MessagesScreen));
        final android = Theme.of(screen).platform == TargetPlatform.android;
        for (final width in [
          390.0,
          320.0,
          280.0,
          240.0,
          600.0,
          900.0,
          1280.0,
          320.0,
        ]) {
          tester.view.physicalSize = Size(width, 850);
          final integrated = width >= 600;
          for (final textScale in [1.0, 2.0]) {
            scale.value = textScale;
            await tester.pumpAndSettle();
            expect(tester.element(find.byType(MessagesScreen)), same(screen));
            expect(
              find.byKey(const ValueKey('workspace-page-back-header')),
              findsNothing,
            );
            if (integrated) {
              expect(title, findsNothing);
              expect(tester.widget<Text>(heading).data, '我的消息');
              final sections = width == 1280 ? sidebar : strip;
              expect(
                tester.getTopLeft(sections).dy,
                tester.getBottomLeft(header).dy,
              );
              if (width == 1280) {
                expect(
                  tester.getRect(sidebar).contains(tester.getCenter(more)),
                  isTrue,
                );
                final first = find.byKey(
                  const ValueKey('message-section-private'),
                );
                expect(
                  tester.getBottomLeft(fans).dy,
                  lessThan(tester.getTopLeft(first).dy),
                );
              } else {
                expect(tester.getCenter(strip).dy, tester.getCenter(fans).dy);
                if (width == 900 && textScale == 1) {
                  expect(
                    tester.getCenter(strip).dx,
                    closeTo(
                      tester.getCenter(find.byType(MessagesScreen)).dx,
                      .1,
                    ),
                  );
                }
                expect(
                  tester.getTopRight(strip).dx,
                  lessThanOrEqualTo(tester.getTopLeft(fans).dx),
                );
              }
            } else {
              expect(header, findsNothing);
            }
            final actionY = tester.getCenter(integrated ? fans : title).dy;
            for (final action in [
              fans,
              readAll,
              more,
              if (!integrated &&
                  android &&
                  mode != WorkspaceNavigationMode.multipleTabs)
                back,
            ]) {
              final rect = tester.getRect(action);
              expect(rect.center.dy, closeTo(actionY, .01));
              expect(rect.width, greaterThanOrEqualTo(48));
              expect(rect.height, greaterThanOrEqualTo(48));
              expect(action.hitTestable(), findsOneWidget);
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(width));
            }
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: integrated ? heading : title,
                matching: find.byType(RichText),
              ),
            );
            expect(paragraph.maxLines, 1);
            expect(paragraph.overflow, TextOverflow.ellipsis);
            expect(tester.takeException(), isNull);
          }
          if (width == 600) {
            scale.value = 1;
            await tester.pumpAndSettle();
            await tester.tap(find.text('测试会话'));
            await tester.pumpAndSettle();
            final localBack = findMaterialTooltip('返回会话列表');
            final multiple = mode == WorkspaceNavigationMode.multipleTabs;
            expect(multiple ? back : localBack, findsNothing);
            expect(findMaterialTooltip('聊天设置'), findsOneWidget);
            await tester.tap(multiple ? localBack : back);
            await tester.pumpAndSettle();
            expect(router.routeInformationProvider.value.uri.path, '/messages');
            expect(findMaterialTooltip('聊天设置'), findsNothing);
            expect(find.text('测试会话'), findsOneWidget);
          }
        }
        final reads = repo.reads;
        expect(findMaterialTooltip('刷新消息'), findsNothing);
        expect(findMaterialTooltip('官方消息页'), findsNothing);
        await tester.tap(more);
        await tester.pumpAndSettle();
        await tester.tap(find.text('重新加载消息'));
        await tester.pumpAndSettle();
        expect(repo.reads, reads + 1);
        if (mode != WorkspaceNavigationMode.multipleTabs) {
          await tester.tap(find.text('测试会话'));
          await tester.pumpAndSettle();
          expect(title, findsNothing);
          expect(findMaterialTooltip('聊天设置'), findsOneWidget);
          expect(find.byType(TextField), findsOneWidget);
          await tester.enterText(find.byType(TextField), '顶栏返回后保留草稿');
          await tester.tap(findMaterialTooltip('返回会话列表'));
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/messages');
          expect(find.text('测试会话'), findsOneWidget);
          await tester.tap(find.text('测试会话'));
          await tester.pumpAndSettle();
          expect(find.text('顶栏返回后保留草稿'), findsOneWidget);
          await tester.tap(findMaterialTooltip('返回会话列表'));
          await tester.pumpAndSettle();
          if (android) {
            await auth.signOut();
            await tester.pumpAndSettle();
            expect(find.text('登录后查看我的消息'), findsOneWidget);
            tester.view.physicalSize = const Size(1280, 850);
            await tester.pumpAndSettle();
            expect(heading, findsOneWidget);
            expect(title, findsNothing);
            expect(more, findsNothing);
            expect(find.text('登录后查看我的消息'), findsOneWidget);
            tester.view.physicalSize = const Size(320, 850);
            await tester.pumpAndSettle();
            expect(
              tester.getCenter(back).dy,
              closeTo(tester.getCenter(title).dy, .01),
            );
            await tester.tap(back);
            await tester.pumpAndSettle();
            expect(router.routeInformationProvider.value.uri.path, '/');
          }
        }
        expect(repo.sends, 0);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.windows,
      }),
    );
  }
}
