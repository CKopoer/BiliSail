import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/platform/macos_application_window.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/detached_window_fake.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

const _windowed = (buttons: Size(90, 30), topInset: 0.0);
const _fullscreen = (buttons: Size.zero, topInset: 0.0);

void main() {
  final bar = _key('workspace-integrated-header');
  final toggle = _key('workspace-sidebar-toggle');
  final search = _key('workspace-search');
  final panel = _key('search-discovery-panel');
  final channel = _key('channel-recommended');
  final body = _key('header-test-body');
  final account = _key('header-test-account');
  final heading = _key('workspace-page-heading');

  testWidgets(
    'desktop content follows the surface when switching palettes',
    (tester) async {
      for (final theme in [
        BiliTheme.light(),
        BiliTheme.dark(neutral: true),
        BiliTheme.dark(),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const BiliAppShell(location: '/', child: SizedBox.expand()),
          ),
        );
        await tester.pumpAndSettle();
        final clip = tester.widget<ClipRRect>(_key('workspace-content-clip'));
        final content = clip.child as ColoredBox;
        expect(content.color, theme.colorScheme.surface);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets('integrated search field and popup follow the dark palette', (
    tester,
  ) async {
    for (final neutral in [false, true, false]) {
      final theme = BiliTheme.dark(neutral: neutral);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: theme,
            home: const BiliAppShell(location: '/', child: SizedBox.expand()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final decoration = tester.widget<TextField>(search).decoration;
      expect(
        decoration?.fillColor,
        neutral ? const Color(0xFF242424) : theme.colorScheme.surface,
      );
      expect(
        decoration?.enabledBorder?.borderSide.color,
        neutral ? const Color(0xFF808080) : theme.colorScheme.outlineVariant,
      );
      expect(
        decoration?.focusedBorder?.borderSide.color,
        theme.colorScheme.primary,
      );
      await tester.tap(search);
      await tester.pumpAndSettle();
      final popup = tester.widget<Material>(
        find.ancestor(of: panel, matching: find.byType(Material)).first,
      );
      expect(
        popup.color,
        neutral ? const Color(0xFF2C2C2C) : theme.colorScheme.surface,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'wide tabs follow the leading controls by default and titles stay centered',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.reset);
      for (final (location, strip) in [
        ('/', _key('home-channel-strip')),
        ('/?channel=dynamic', _key('home-channel-strip')),
        ('/?channel=live', _key('workspace-live-section-strip')),
        ('/?channel=favorites', _key('home-channel-strip')),
        ('/me', null),
        ('/messages', null),
        ('/featured', null),
        ('/video/BV1234567890', null),
        ('/settings', null),
        ('/downloads', null),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: BiliAppShell(
              key: ValueKey(location),
              location: location,
              accountBuilder: (_) => const SizedBox.square(dimension: 44),
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final midpoint = tester.getCenter(bar).dx;
        if (strip == null) {
          expect(
            tester.getCenter(heading).dx,
            closeTo(midpoint, .1),
            reason: location,
          );
        } else {
          final expectedLeft = search.evaluate().isEmpty
              ? tester.getRect(_key('workspace-return-to-playback')).right
              : tester.getRect(search).right + 10;
          final rect = tester.getRect(strip);
          expect(rect.left, closeTo(expectedLeft, .1), reason: location);
          expect(rect.center.dx, lessThan(midpoint), reason: location);
        }
        expect(tester.takeException(), isNull, reason: location);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'centered wide navigation yields to controls on resize',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 850);
      addTearDown(tester.view.reset);
      final windows = _key('header-test-controls');
      final mac = defaultTargetPlatform == TargetPlatform.macOS;
      final footprint = ValueNotifier(_windowed);
      addTearDown(footprint.dispose);
      for (final (location, target) in [
        ('/', _key('home-channel-strip')),
        ('/?channel=live', _key('workspace-live-section-strip')),
        ('/?channel=dynamic', _key('home-channel-strip')),
        ('/me', heading),
        ('/featured', heading),
        ('/messages', heading),
        ('/downloads', heading),
        ('/settings', heading),
        ('/user/42', heading),
        ('/history', heading),
        ('/topic/12', heading),
        ('/dynamic/123', heading),
        ('/dynamic/resource/456', heading),
        ('/article/100', heading),
        ('/opus/123', heading),
        ('/article-list/42', heading),
        ('/video/BV1234567890', heading),
      ]) {
        final app = MaterialApp(
          theme: BiliTheme.light(),
          home: BiliAppShell(
            key: ValueKey(location),
            location: location,
            navigationMode: WorkspaceNavigationMode.singlePage,
            wideTabAlignment: WideTabAlignment.center,
            windowControlsBuilder: mac
                ? null
                : (_) => const SizedBox(
                    key: ValueKey('header-test-controls'),
                    width: 138,
                    height: 44,
                  ),
            dragRegionBuilder: mac ? null : (_, child) => child,
            accountBuilder: (_) => const SizedBox.square(dimension: 44),
            child: const SizedBox.expand(),
          ),
        );
        await tester.pumpWidget(
          mac ? MacOSMainCaption(notifier: footprint, child: app) : app,
        );
        for (final width in [1440.0, 600.0, 1280.0]) {
          tester.view.physicalSize = Size(width, 850);
          await tester.pumpAndSettle();
          final rect = tester.getRect(target);
          final left = search.evaluate().isEmpty
              ? tester.getRect(toggle).right
              : tester.getRect(search).right;
          final right = mac ? width : tester.getRect(windows).left;
          expect(rect.left, greaterThanOrEqualTo(left), reason: location);
          expect(rect.right, lessThanOrEqualTo(right), reason: location);
          if (width >= 1280) {
            expect(rect.center.dx, closeTo(width / 2, .1), reason: location);
          }
          if (location == '/' && width == 600) {
            final last = _key('channel-categories');
            await tester.ensureVisible(last);
            await tester.pumpAndSettle();
            expect(last.hitTestable(), findsOneWidget);
          }
          expect(tester.takeException(), isNull, reason: location);
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'wide tablet uses one row after the safe area across rotations',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.display.size = const Size(1280, 800);
      tester.view.padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.resetSize);
      await tester.pumpWidget(
        MaterialApp(
          theme: BiliTheme.light(),
          home: BiliAppShell(
            location: '/',
            accountBuilder: (_) => const SizedBox.square(
              key: ValueKey('header-test-account'),
              dimension: 44,
            ),
            child: const SizedBox.expand(key: ValueKey('header-test-body')),
          ),
        ),
      );
      final page = tester.element(body);
      for (final size in [
        const Size(800, 1280),
        const Size(1024, 768),
        const Size(600, 960),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.element(body), same(page));
        expect(tester.getRect(bar), Rect.fromLTWH(0, 24, size.width, 52));
        expect(tester.getTopLeft(body).dy, 76);
        expect(tester.widget<TextField>(search).readOnly, isTrue);
        expect(
          tester.widget<TextButton>(channel).style?.shape?.resolve({}),
          isA<StadiumBorder>(),
        );
        expect(_key('workspace-sidebar-toolbar'), findsNothing);
        for (final target in [toggle, search, channel, account]) {
          expect(tester.getCenter(target).dy, 50);
        }
        expect(
          tester.getRect(toggle).right,
          lessThanOrEqualTo(tester.getRect(account).left),
        );
        expect(
          tester.getRect(account).right,
          lessThan(tester.getRect(search).left),
        );
        expect(
          tester.getRect(search).right,
          lessThan(tester.getRect(channel).left),
        );
        expect(channel.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'desktop search centers on the header without moving or covering window actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      var drags = 0, accounts = 0, controls = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: BiliTheme.dark(),
            home: BiliAppShell(
              location: '/',
              dragRegionBuilder: (_, child) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => drags++,
                child: child,
              ),
              windowControlsBuilder: (_) => GestureDetector(
                key: const ValueKey('header-test-controls'),
                behavior: HitTestBehavior.opaque,
                onTap: () => controls++,
                child: const SizedBox(width: 138, height: 44),
              ),
              accountBuilder: (_) => IconButton(
                key: const ValueKey('header-test-account'),
                onPressed: () => accounts++,
                icon: const Icon(Icons.person),
              ),
              child: const SizedBox.expand(key: ValueKey('header-test-body')),
            ),
          ),
        ),
      );
      final windows = _key('header-test-controls');
      for (final width in [1280.0, 900.0, 760.0, 600.0]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpAndSettle();
        expect(tester.getRect(bar), Rect.fromLTWH(0, 0, width, 44));
        expect(tester.getTopLeft(body).dy, 44);
        expect(tester.getRect(windows).right, width);
        expect(_key('dual-window-caption'), findsNothing);
        final playback = _key('workspace-return-to-playback');
        for (final target in [
          toggle,
          search,
          channel,
          account,
          playback,
          windows,
        ]) {
          expect(tester.getCenter(target).dy, 22);
        }
        final returnButton = tester.getRect(playback);
        final avatar = tester.getRect(account);
        final collapsed = tester.getRect(search);
        expect(
          tester.getRect(toggle).right,
          lessThanOrEqualTo(returnButton.left),
        );
        expect(returnButton.right, lessThanOrEqualTo(avatar.left));
        expect(avatar.right, lessThan(collapsed.left));
        final before = drags;
        await tester.dragFrom(
          tester.getRect(windows).centerLeft - const Offset(24, 0),
          const Offset(-60, 10),
        );
        expect(drags, before + 1);
        await tester.tap(search);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 130));
        expect(
          tester.getRect(search).center.dx,
          greaterThan(collapsed.center.dx),
        );
        expect(
          tester.getRect(panel).left,
          closeTo(tester.getRect(search).left, .1),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
        final expanded = tester.getRect(search);
        expect(expanded.center.dx, closeTo(tester.getCenter(bar).dx, .1));
        expect(expanded.width, greaterThan(collapsed.width));
        expect(
          tester.getRect(panel).center.dx,
          closeTo(expanded.center.dx, .1),
        );
        expect(tester.getRect(panel).width, closeTo(expanded.width, .1));
        expect(tester.getRect(account), avatar);
        expect(tester.getRect(playback), returnButton);
        expect(expanded.left, greaterThan(avatar.right));
        expect(expanded.right, lessThan(tester.getRect(windows).left));
        await tester.tap(account);
        await tester.pumpAndSettle();
        expect(tester.getRect(search), collapsed);
        await tester.tap(windows);
        expect(drags, before + 1);
        expect(controls, drags);
        expect(accounts, drags);
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'Mac search stays centered across native caption changes with a back button',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 720);
      addTearDown(tester.view.reset);
      final footprint = ValueNotifier(_windowed);
      addTearDown(footprint.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MacOSMainCaption(
            notifier: footprint,
            child: MaterialApp(
              home: BiliAppShell(
                location: '/search?q=cat',
                navigationMode: WorkspaceNavigationMode.singlePage,
                accountBuilder: (_) => const SizedBox.square(dimension: 44),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final back = _key('workspace-back');
      expect(back, findsOneWidget);
      final collapsed = tester.getRect(search);
      await tester.tap(search);
      await tester.pumpAndSettle();
      for (final metrics in [_windowed, _fullscreen, _windowed]) {
        footprint.value = metrics;
        // Native controls can disappear while the search is already open.
        // The first frame should keep the input and its overlay in place.
        await tester.pump();
        expect(
          tester.getCenter(search).dx,
          closeTo(tester.getCenter(bar).dx, .1),
        );
        expect(
          tester.getCenter(panel).dx,
          closeTo(tester.getCenter(bar).dx, .1),
        );
        expect(
          tester.getRect(search).left,
          greaterThan(tester.getRect(back).right),
        );
        expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.getRect(search), collapsed);
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'Mac system fullscreen changes only the main caption in $mode',
      (tester) async {
        const channel = MethodChannel('bilisail/application_window');
        const footprint = {'viewId': 41, 'width': 90.0, 'height': 28.0};
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'attachMainWindow' => footprint,
            'getWindowFocus' => {'revision': 1, 'viewId': 41},
            _ => null,
          },
        );
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          channel.setMethodCallHandler(null);
        });
        final native = FakeDetachedWindow(
          mainView: tester.view,
          viewId: 41,
          size: const Size(1120, 800),
          title: 'Main',
          onCloseRequested: () {},
        );
        addTearDown(native.dispose);
        final main = MacOSApplicationWindow(native);
        await main.prepare();
        await tester.pumpWidget(
          main.wrap(
            MaterialApp(
              theme: BiliTheme.light(),
              home: BiliAppShell(
                location: '/',
                navigationMode: mode,
                child: const SizedBox.expand(key: ValueKey('header-test-body')),
              ),
            ),
          ),
          wrapWithView: false,
        );
        await tester.pumpAndSettle();
        final page = tester.element(body);
        final multi = mode == WorkspaceNavigationMode.multipleTabs;
        final first = multi ? _key('workspace-tab-strip') : toggle;
        final field = tester.widget<TextField>(search).controller!;
        field.text = '保留草稿';
        final initial = tester.getRect(first);
        expect(initial.left, 90);
        expect(tester.getRect(body).top, multi ? 88 : 44);
        Future<void> notify(
          Map<String, Object> metrics, {
          double expectedInset = 0,
        }) async {
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('mainCaptionChanged', metrics),
            ),
            (_) {},
          );
          await tester.pumpAndSettle();
          expect(tester.element(body), same(page));
          expect(tester.getRect(body).top, (multi ? 88 : 44) + expectedInset);
          expect(tester.widget<TextField>(search).controller, same(field));
          expect(field.text, '保留草稿');
          expect(main.service.isFullScreen, isFalse);
          expect(tester.takeException(), isNull);
        }

        expect(_key('macos-main-drag'), findsOneWidget);
        await notify({'viewId': 42, 'width': 0, 'height': 0});
        expect(tester.getRect(first), initial);
        await notify({'viewId': 41, 'width': 0, 'height': 0});
        if (multi) {
          expect(tester.getRect(first).left, tester.getRect(bar).left);
        } else {
          expect(
            tester.getCenter(toggle).dx,
            tester.getCenter(_key('workspace-brand-logo')).dx,
          );
        }
        expect(_key('macos-main-drag'), findsNothing);
        // The native tab strip may remain visible in fullscreen. Leaving
        // fullscreen with both tabs open can expose the title bar as well.
        for (final inset in [27.0, 55.0]) {
          await notify({...footprint, 'topInset': inset}, expectedInset: inset);
          expect(tester.getRect(first).left, lessThan(initial.left));
          expect(_key('macos-main-drag'), findsNothing);
        }
        await notify({...footprint, 'viewId': 42}, expectedInset: 55);
        await notify(footprint);
        expect(tester.getRect(first), initial);
        expect(_key('macos-main-drag'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'Mac single-page media and account respect native buttons and system fullscreen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 700);
      addTearDown(tester.view.reset);
      final footprint = ValueNotifier(_windowed);
      addTearDown(footprint.dispose);
      for (final location in [
        '/featured',
        '/me',
        '/messages',
        '/downloads',
        '/settings',
        '/video/BV1234567890',
      ]) {
        await tester.pumpWidget(
          MacOSMainCaption(
            notifier: footprint,
            child: MaterialApp(
              theme: BiliTheme.dark(),
              home: BiliAppShell(
                location: location,
                navigationMode: WorkspaceNavigationMode.singlePage,
                child: const SizedBox.expand(key: ValueKey('header-test-body')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final page = tester.element(body);
        final windowed = tester.getRect(toggle);
        expect(windowed.left, 90);
        expect(tester.getRect(body).top, 44);
        footprint.value = _fullscreen;
        await tester.pumpAndSettle();
        expect(
          tester.getCenter(toggle).dx,
          tester.getCenter(_key('workspace-brand-logo')).dx,
        );
        expect(tester.getRect(body).top, 44);
        footprint.value = _windowed;
        await tester.pumpAndSettle();
        expect(tester.getRect(toggle), windowed);
        expect(tester.element(body), same(page));
        expect(tester.takeException(), isNull);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Mac caption respects interface scale and releases the narrow window inset in fullscreen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 800);
      addTearDown(tester.view.reset);
      final footprint = ValueNotifier(_windowed);
      addTearDown(footprint.dispose);
      await tester.pumpWidget(
        MacOSMainCaption(
          notifier: footprint,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(devicePixelRatio: 1.5),
              child: child!,
            ),
            home: const BiliAppShell(location: '/', child: SizedBox.expand()),
          ),
        ),
      );
      expect(tester.getRect(toggle).left, 60);
      tester.view.physicalSize = const Size(500, 800);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      final windowed = tester.getRect(search);
      footprint.value = _fullscreen;
      await tester.pumpAndSettle();
      expect(tester.getRect(search).top, windowed.top - 20);
      footprint.value = (buttons: Size.zero, topInset: 42.0);
      await tester.pumpAndSettle();
      expect(tester.getRect(search).top, windowed.top - 20 + 28);
      footprint.value = _windowed;
      await tester.pumpAndSettle();
      expect(tester.getRect(search), windowed);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
