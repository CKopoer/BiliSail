import 'package:bilisail/app/router.dart';
import 'package:bilisail/core/platform/android_playback_links.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/app_lifecycle.dart';
import '../../support/memory_settings_repository.dart';

void main() {
  const channel = MethodChannel('bilisail/playback_links');
  const title = '用哔帆打开 B 站链接';

  Future<void> mount(WidgetTester tester, {bool android = false}) async {
    final router = createBiliRouter(
      initialLocation: '/settings?section=layout',
      playerBuilder: (_, _, _) => const SizedBox(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (android)
            androidPlaybackLinksProvider.overrideWithValue(
              const AndroidPlaybackLinks(),
            ),
          settingsRepositoryProvider.overrideWithValue(
            MemorySettingsRepository(),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: AppNoticeHost.builder,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Android opens system defaults and refreshes the linked domain count',
    (tester) async {
      var count = 0, opens = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'associatedCount') return count;
        expect(call.method, 'openSettings');
        opens++;
        return opens == 1;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await mount(tester, android: true);
      expect(find.text(title), findsOneWidget);
      expect(find.textContaining('若已关联其他应用'), findsOneWidget);
      await tester.ensureVisible(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(opens, 1);
      await sendAppLifecycleState(tester, AppLifecycleState.paused);
      count = 2;
      await sendAppLifecycleState(tester, AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.textContaining('已关联 2 个域名'), findsOneWidget);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.textContaining('请在系统应用设置中'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'other platforms have no Android association settings',
    (tester) async {
      await mount(tester);
      expect(find.text(title), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.windows,
    }),
  );
}
