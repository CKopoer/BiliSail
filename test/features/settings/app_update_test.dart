import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../support/douyin_sans_test_font.dart';
import '../../support/television_test_host.dart';

import 'package:flutter/services.dart';

import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/settings/application/app_update_controller.dart';
import 'package:bilisail/features/settings/application/update_download_controller.dart';
import 'package:bilisail/features/settings/data/github_update_repository.dart';
import 'package:bilisail/features/settings/data/installed_app_version.dart';
import 'package:bilisail/features/settings/data/sqlite_update_check_store.dart';
import 'package:bilisail/features/settings/domain/app_update.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/presentation/app_update_host.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/features/settings/presentation/update_download_panel.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/app_network_image.dart';
import 'package:bilisail/shared/ui/bili_theme.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

AppVersion _version(String value) =>
    AppVersion.tryParse(value) ?? (throw StateError(value));
AppRelease _release(
  String value, {
  String notes = '',
  bool prerelease = false,
}) => AppRelease(
  version: _version(value),
  notes: notes,
  prerelease: prerelease,
  url: Uri.https('github.com', '/CKopoer/BiliSail/releases/tag/v$value'),
);
Map<String, Object?> _jsonRelease(
  String tag, {
  bool draft = false,
  bool prerelease = false,
  String? url,
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'html_url':
      url ??
      Uri.https('github.com', '/CKopoer/BiliSail/releases/tag/$tag').toString(),
  'body': '更新说明',
};

ProviderContainer _container(
  AppUpdateRepository repository,
  UpdateCheckStore store, {
  DateTime? now,
  _SettingsRepository? settings,
  UpdateFiles? files,
}) {
  final container = ProviderContainer(
    overrides: [
      appUpdateRepositoryProvider.overrideWithValue(repository),
      if (files != null) updateFilesProvider.overrideWithValue(files),
      settingsRepositoryProvider.overrideWithValue(
        settings ?? _SettingsRepository(),
      ),
      updateCheckStoreProvider.overrideWithValue(store),
      updateClockProvider.overrideWithValue(() => now ?? DateTime(2026, 10, 6)),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Widget _app(
  _UpdateRepository repository,
  _CheckStore store,
  List<Uri> opened, {
  Widget home = const Scaffold(body: Text('首页')),
  bool openSucceeds = true,
  ThemeData? theme,
  DateTime? now,
  _SettingsRepository? settings,
  UpdateFiles? files,
}) {
  final navigatorKey = GlobalKey<NavigatorState>();
  return ProviderScope(
    overrides: [
      appUpdateRepositoryProvider.overrideWithValue(repository),
      if (files != null) updateFilesProvider.overrideWithValue(files),
      updateCheckStoreProvider.overrideWithValue(store),
      updateClockProvider.overrideWithValue(() => now ?? DateTime(2026, 10, 6)),
      settingsRepositoryProvider.overrideWithValue(
        settings ?? _SettingsRepository(),
      ),
      appUpdateLinkOpenerProvider.overrideWithValue((uri) async {
        opened.add(uri);
        return openSucceeds;
      }),
      webLinkOpenerProvider.overrideWithValue((uri) async {
        opened.add(uri);
        return openSucceeds;
      }),
    ],
    child: MaterialApp(
      theme: theme,
      navigatorKey: navigatorKey,
      builder: (context, child) => AppUpdateHost(
        navigatorKey: navigatorKey,
        child: AppNoticeHost.builder(context, child),
      ),
      home: home,
    ),
  );
}

void main() {
  group('update download progress', () {
    final release = _downloadable();
    final asset = release.assets.single;

    test('scales the speed at binary unit boundaries', () {
      const kib = 1024;
      const mib = 1024 * kib;
      const gib = 1024 * mib;
      for (final (speed, expected) in [
        (0, '0 B/s'),
        (1, '1 B/s'),
        (1023, '1023 B/s'),
        (kib, '1.0 KiB/s'),
        (1536, '1.5 KiB/s'),
        (512 * kib, '512.0 KiB/s'),
        (mib, '1.0 MiB/s'),
        (mib + 512 * kib, '1.5 MiB/s'),
        (gib, '1.0 GiB/s'),
      ]) {
        final task = UpdateDownload(release, asset, bytes: 25, speed: speed);
        expect(updateDownloadProgressText(task), '25% · $expected');
      }
    });

    test('replaces the speed with the verification message at completion', () {
      final task = UpdateDownload(
        release,
        asset,
        bytes: asset.size,
        speed: 512,
      );
      expect(updateDownloadProgressText(task), '正在校验 SHA-256…');
    });
  });

  testWidgets(
    'switch source, continue after dismissing the prompt, explicitly install from About',
    (tester) async {
      final settings = _SettingsRepository();
      final files = _UpdateFiles();
      final repository = _UpdateRepository()..release = _downloadable();
      final opened = <Uri>[];
      await tester.pumpWidget(
        _app(
          repository,
          _CheckStore(),
          opened,
          files: files,
          settings: settings,
          home: const Scaffold(
            body: SettingsScreen(category: SettingsCategory.about),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(files.calls, 0);
      await tester.tap(find.text('更新下载源').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('镜像需支持 GitHub API'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'http://invalid.example');
      await tester.tap(find.text('使用自定义镜像'));
      await tester.pumpAndSettle();
      expect(find.textContaining('请输入有效'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'https://proxy.example/base',
      );
      await tester.tap(find.text('使用自定义镜像'));
      await tester.pumpAndSettle();
      expect(settings.settings.updateMirror, 'https://proxy.example/base/');
      await tester.tap(find.text('下载更新'));
      await tester.pump();
      expect(find.text('0% · 0 B/s'), findsWidgets);
      expect(files.mirror, settings.settings.updateMirror);
      expect(files.calls, 1);
      await tester.tap(find.text('稍后再说'));
      await tester.pumpAndSettle();
      expect(files.token?.isCancelled, isFalse);
      files.complete.complete('verified.apk');
      await tester.pumpAndSettle();
      expect(files.installs, 0);
      await tester.ensureVisible(find.text('安装更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装更新'));
      await tester.pumpAndSettle();
      expect(files.installs, 1);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'single transfer, cancellation and stale completions are isolated',
    () async {
      final files = _UpdateFiles();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(_SettingsRepository()),
          updateFilesProvider.overrideWithValue(files),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(updateDownloadProvider.notifier);
      final release = _downloadable();
      final pending = controller.start(release, release.assets.first);
      await controller.start(release, release.assets.first);
      expect(files.calls, 1);
      controller.reconcile(null);
      expect(files.token?.isCancelled, isTrue);
      files.complete.complete('old.apk');
      await pending;
      expect(container.read(updateDownloadProvider), isNull);
    },
  );

  testWidgets('font migration waits for setup and does not require an update', (
    tester,
  ) async {
    final store = _FontMigration({MigratedFont.danmaku});
    final container = _container(_UpdateRepository(), _CheckStore());
    final navigator = GlobalKey<NavigatorState>();
    Widget app({required bool ready}) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => AppUpdateHost(
          enabled: ready,
          fontMigration: store,
          navigatorKey: navigator,
          child: child!,
        ),
        home: const Scaffold(),
      ),
    );
    await tester.pumpWidget(app(ready: false));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.shown, 0);
    await tester.pumpWidget(app(ready: true));
    await tester.pumpAndSettle();
    expect(find.text('字体变更'), findsOneWidget);
    expect(find.textContaining('抖音美好体'), findsOneWidget);
    expect(find.textContaining('设置 → 弹幕 → 弹幕字体'), findsOneWidget);
    expect(find.textContaining('界面字体'), findsNothing);
    expect(find.textContaining('字幕字体'), findsNothing);
    expect(store.shown, 1);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app(ready: true));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.shown, 1);
  });

  testWidgets('startup prompts wait for setup and the active layout dialog', (
    tester,
  ) async {
    final repo = _UpdateRepository()..release = _release('0.2.0');
    final container = _container(repo, _CheckStore());
    final navigator = GlobalKey<NavigatorState>();
    final enabled = ValueNotifier(false);
    final fonts = _FontMigration({
      MigratedFont.interface,
      MigratedFont.subtitle,
    });
    addTearDown(enabled.dispose);
    Route<Object?>? active;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          builder: (context, child) => ValueListenableBuilder(
            valueListenable: enabled,
            builder: (context, ready, _) => AppUpdateHost(
              enabled: ready,
              fontMigration: fonts,
              activeDialog: () => active,
              navigatorKey: navigator,
              child: child!,
            ),
          ),
          home: const Scaffold(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.calls, 0);
    final dialog = DialogRoute<Object?>(
      context: navigator.currentContext!,
      builder: (_) => const AlertDialog(title: Text('界面模式')),
    );
    active = dialog;
    unawaited(navigator.currentState!.push(dialog));
    enabled.value = true;
    await tester.pumpAndSettle();
    expect(repo.calls, 1);
    expect(find.text('界面模式'), findsOneWidget);
    expect(fonts.shown, 0);
    expect(find.text('发现新版本 0.2.0'), findsNothing);
    active = null;
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.textContaining('设置 → 外观与显示 → 界面字体'), findsOneWidget);
    expect(find.textContaining('播放器设置 → 字幕 → 字幕字体'), findsOneWidget);
    expect(find.text('发现新版本 0.2.0'), findsNothing);
    expect(fonts.shown, 1);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('发现新版本 0.2.0'), findsOneWidget);
  });

  testWidgets(
    'TV long release notes scroll from the remote without opening a link',
    (tester) async {
      final repo = _UpdateRepository()
        ..release = _release('0.2.0', notes: '更新说明\n\n' * 80);
      final opened = <Uri>[];
      await tester.pumpWidget(
        withTelevisionScope(_app(repo, _CheckStore(), opened), enabled: true),
      );
      await tester.pumpAndSettle();
      final url = find.text(repo.release!.url.toString());
      final scroll = Scrollable.of(tester.element(url)).position;
      expect(scroll.pixels, 0);
      await pressRemote(tester, LogicalKeyboardKey.arrowLeft);
      await pressRemote(tester, LogicalKeyboardKey.arrowLeft);
      await pressRemote(tester);
      expect(scroll.pixels, greaterThan(0));
      await pressRemote(tester, LogicalKeyboardKey.arrowLeft);
      await pressRemote(tester);
      expect(scroll.pixels, 0);
      await remoteBack(tester);
      expect(opened, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  for (final failSave in [false, true]) {
    testWidgets(
      'prerelease switch controls the next check and rolls back failed saves: $failSave',
      (tester) async {
        final settings = _SettingsRepository()..failSave = failSave;
        final repository = _UpdateRepository();
        await tester.pumpWidget(
          _app(
            repository,
            _CheckStore()..day = '2026-10-06',
            [],
            settings: settings,
            home: const Scaffold(
              body: SettingsScreen(category: SettingsCategory.about),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final toggle = find.widgetWithText(SwitchListTile, '检查预发布更新');
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(settings.settings.checkPrereleaseUpdates, !failSave);
        expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
        expect(
          find.text('设置保存失败，请重试'),
          failSave ? findsOneWidget : findsNothing,
        );
        final check = find.widgetWithText(FilledButton, '检查更新');
        await tester.ensureVisible(check);
        await tester.pumpAndSettle();
        await tester.tap(check);
        await tester.pumpAndSettle();
        expect(repository.requestedPrereleases, [!failSave]);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final (older, newer) in [
    ('0.1.0+1', 'v0.1.0+2'),
    ('0.9.0+90', '0.10.0+1'),
    ('1.0.9', '1.0.10'),
    ('1.0.0-beta.9', '1.0.0-beta.10'),
    ('1.0.0-rc.9', '1.0.0'),
    ('1.0.0-alpha', '1.0.0-alpha.1'),
    ('1.0.0-1', '1.0.0-alpha'),
  ]) {
    test('numeric version precedence: $older < $newer', () {
      expect(_version(newer).compareTo(_version(older)), greaterThan(0));
      expect(_version(older).compareTo(_version(newer)), lessThan(0));
    });
  }
  test('non-numeric build metadata has no semantic precedence', () {
    expect(_version('1.0.0+sha.a').compareTo(_version('1.0.0+sha.b')), 0);
    for (final invalid in [
      '1.2',
      '01.2.3',
      '1.2.3-01',
      '1.2.3+',
      'v../../x',
      '1.2.3\n',
      '1.2.3+9999999999999999999999',
    ]) {
      expect(AppVersion.tryParse(invalid), isNull, reason: invalid);
    }
  });
  test(
    'select greatest full release, excluding draft and prerelease flags',
    () {
      final release = GitHubUpdateRepository.parseReleases(
        jsonEncode([
          _jsonRelease('v8.0.0', draft: true),
          _jsonRelease('v9.0.0', prerelease: true),
          _jsonRelease('v0.2.0'),
          _jsonRelease('notes'),
          _jsonRelease(
            'v0.3.0+10',
            url: 'https://github.com/CKopoer/BiliSail/releases/tag/v0.3.0%2B10',
          ),
          _jsonRelease('v0.3.0+2'),
          _jsonRelease('v0.1.0+200'),
        ]),
      );
      expect(release?.version.label, '0.3.0+10');
      expect(release?.prerelease, isFalse);
    },
  );
  test('empty and draft/prerelease-only lists have no full release', () {
    for (final releases in [
      <Map<String, Object?>>[],
      [_jsonRelease('v9.0.0', draft: true)],
      [_jsonRelease('v9.0.0', prerelease: true)],
      [
        _jsonRelease('v9.0.0', draft: true),
        _jsonRelease('v8.0.0', prerelease: true),
        _jsonRelease('nightly', prerelease: true),
      ],
    ]) {
      expect(
        GitHubUpdateRepository.parseReleases(jsonEncode(releases)),
        isNull,
      );
    }
  });
  test('opted-in checks compare both channels and always exclude drafts', () {
    final release = GitHubUpdateRepository.parseReleases(
      jsonEncode([
        _jsonRelease('v10.0.0', draft: true),
        _jsonRelease('v11.0.0', draft: true, prerelease: true),
        _jsonRelease('v0.2.0+20'),
        _jsonRelease('v0.3.0+2', prerelease: true),
        _jsonRelease('v0.3.0+10', prerelease: true),
      ]),
      includePrereleases: true,
    );
    expect(release?.version.label, '0.3.0+10');
    expect(release?.prerelease, isTrue);
    final stable = GitHubUpdateRepository.parseReleases(
      jsonEncode([
        _jsonRelease('v0.3.0-beta.2', prerelease: true),
        _jsonRelease('v0.3.0'),
        _jsonRelease('v0.2.0+999', prerelease: true),
      ]),
      includePrereleases: true,
    );
    expect(stable?.version.label, '0.3.0');
    expect(stable?.prerelease, isFalse);
    expect(
      GitHubUpdateRepository.parseReleases(
        jsonEncode([_jsonRelease('v9.0.0', draft: true)]),
        includePrereleases: true,
      ),
      isNull,
    );
  });
  test('opted-in prereleases retain protocol and link validation', () {
    for (final release in [
      _jsonRelease('nightly', prerelease: true),
      _jsonRelease('v9.0.0', prerelease: true, url: 'https://evil.example'),
      {..._jsonRelease('v9.0.0', prerelease: true), 'draft': 'false'},
      {..._jsonRelease('v9.0.0'), 'prerelease': 'true'},
    ]) {
      expect(
        () => GitHubUpdateRepository.parseReleases(
          jsonEncode([release]),
          includePrereleases: true,
        ),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.protocol,
          ),
        ),
      );
    }
  });
  test('GitHub draft and prerelease fields must be JSON booleans', () {
    for (final field in ['draft', 'prerelease']) {
      for (final value in <Object?>[null, 'false', 'true', 0, 1]) {
        expect(
          () => GitHubUpdateRepository.parseReleases(
            jsonEncode([
              {..._jsonRelease('v1.0.0'), field: value},
            ]),
          ),
          throwsA(
            isA<AppFailure>().having(
              (e) => e.kind,
              'kind',
              AppFailureKind.protocol,
            ),
          ),
          reason: '$field: $value',
        );
      }
    }
  });
  test('malformed and untrusted release responses are failures', () {
    for (final body in [
      '{}',
      '[null]',
      'not-json',
      jsonEncode([_jsonRelease('nightly')]),
      jsonEncode([_jsonRelease('v1.0.0', url: 'https://evil.example/release')]),
      jsonEncode([
        _jsonRelease(
          'v1.0.0',
          url: 'https://github.com/Other/Repo/releases/tag/v1.0.0',
        ),
      ]),
      jsonEncode([
        _jsonRelease(
          'v1.0.0',
          url: 'https://user:pass@github.com/CKopoer/BiliSail/releases/tag/v1.0.0',
        ),
      ]),
      jsonEncode([
        _jsonRelease(
          'v1.0.0',
          url:
              'https://github.com/CKopoer/BiliSail/releases/tag/v1.0.0?token=x',
        ),
      ]),
    ]) {
      expect(
        () => GitHubUpdateRepository.parseReleases(body),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.protocol,
          ),
        ),
      );
    }
  });
  test('release body and displayed notes have capacity limits', () {
    expect(
      () => GitHubUpdateRepository.parseReleases(
        ' ' * (GitHubUpdateRepository.maxResponseBytes + 1),
      ),
      throwsA(isA<AppFailure>()),
    );
    final release = GitHubUpdateRepository.parseReleases(
      jsonEncode([
        {..._jsonRelease('v1.0.0'), 'body': 'a' * 13000},
      ]),
    );
    expect(release?.notes.length, lessThan(12100));
    expect(release?.notes, contains('完整说明'));
  });
  test('automatic and manual checks use the current download source', () async {
    const api =
        'https://api.github.com/repos/CKopoer/BiliSail/releases?per_page=100';
    final urls = <Uri>[];
    final repository = GitHubUpdateRepository(
      versionLoader: () async => _version('0.1.0+1'),
      fetcher: (url, _) async {
        urls.add(url);
        return jsonEncode([_jsonRelease('v0.2.0+2')]);
      },
    );
    addTearDown(repository.close);
    final settings = _SettingsRepository()
      ..settings = AppSettings(updateMirror: updateMirrors.first);
    final container = _container(
      repository,
      _CheckStore(),
      settings: settings,
      files: _UpdateFiles(),
    );
    final controller = container.read(appUpdateControllerProvider.notifier);
    final preferences = container.read(settingsControllerProvider.notifier);
    await controller.checkOnStartup();
    expect(urls.single.toString(), '${updateMirrors.first}$api');
    expect(
      controller.takePendingRelease()?.metadataMirror,
      updateMirrors.first,
    );
    for (final source in [
      ...updateMirrors,
      'https://proxy.example/base/',
      '',
    ]) {
      await preferences.setUpdateMirror(source);
      urls.clear();
      await controller.checkManually();
      expect(urls.single.toString(), '$source$api');
      final release = controller.takePendingRelease();
      expect(release?.metadataMirror, source);
      expect(release?.url.host, 'github.com');
    }
    final directOnly = _container(
      repository,
      _CheckStore(),
      settings: _SettingsRepository()
        ..settings = AppSettings(updateMirror: updateMirrors.last),
    );
    await directOnly.read(appUpdateControllerProvider.notifier).checkManually();
    expect(urls.last.toString(), api);
  });
  test(
    'switching source cancels late results without clearing the new check',
    () async {
      final first = Completer<AppRelease?>();
      final second = Completer<AppRelease?>();
      final repository = _UpdateRepository()..pending = first;
      final store = _CheckStore();
      final container = _container(repository, store, files: _UpdateFiles());
      final controller = container.read(appUpdateControllerProvider.notifier);
      final stale = controller.checkOnStartup();
      await Future<void>.delayed(Duration.zero);
      final previous = repository.cancellation;
      await container
          .read(settingsControllerProvider.notifier)
          .setUpdateMirror(updateMirrors.first);
      expect(previous?.isCancelled, isTrue);
      repository.pending = second;
      final active = controller.checkManually();
      first.completeError(const AppFailure(AppFailureKind.network, '旧地址不可用'));
      await stale;
      expect(container.read(appUpdateControllerProvider).checking, isTrue);
      expect(identical(active, controller.checkManually()), isTrue);
      second.complete(_release('0.2.0+1'));
      await active;
      expect(controller.takePendingRelease()?.version.label, '0.2.0+1');
      expect(repository.calls, 2);
      expect(store.day, isNull);
    },
  );
  test(
    'mirror failures never retry directly or accept unsafe prefixes',
    () async {
      final urls = <Uri>[];
      final repository = GitHubUpdateRepository(
        versionLoader: () async => _version('0.1.0+1'),
        fetcher: (url, _) async {
          urls.add(url);
          return '<html>unsupported</html>';
        },
      );
      addTearDown(repository.close);
      for (final source in [
        'http://proxy.example/',
        'https://proxy.example/',
      ]) {
        await expectLater(
          repository.latestRelease(RequestCancellation(), mirror: source),
          throwsA(
            isA<AppFailure>().having(
              (e) => e.kind,
              'kind',
              AppFailureKind.protocol,
            ),
          ),
        );
      }
      expect(urls.single.host, 'proxy.example');
    },
  );
  test('cancelled repository reads do not return late success', () async {
    final result = Completer<String>();
    final cancellation = RequestCancellation();
    final repository = GitHubUpdateRepository(
      versionLoader: () async => _version('0.1.0+1'),
      fetcher: (_, _) => result.future,
    );
    final read = repository.latestRelease(cancellation);
    final expectation = expectLater(
      read,
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
    cancellation.cancel();
    result.complete('[]');
    await expectation;
    repository.close();
  });
  for (final automatic in [true, false]) {
    for (final includePrereleases in [false, true]) {
      for (final hasFullRelease in [true, false]) {
        test(
          '${automatic ? 'automatic' : 'manual'} check includes prereleases: '
          '$includePrereleases, '
          'with full release available: $hasFullRelease',
          () async {
            final repository = GitHubUpdateRepository(
              versionLoader: () async => _version('0.1.0+1'),
              fetcher: (_, _) async => jsonEncode([
                _jsonRelease('v9.0.0', prerelease: true),
                _jsonRelease('v8.0.0', draft: true),
                if (hasFullRelease) _jsonRelease('v0.2.0+1'),
              ]),
            );
            addTearDown(repository.close);
            final store = _CheckStore();
            final container = _container(
              repository,
              store,
              settings: _SettingsRepository()
                ..settings = AppSettings(
                  checkPrereleaseUpdates: includePrereleases,
                ),
            );
            final controller = container.read(
              appUpdateControllerProvider.notifier,
            );
            if (automatic) {
              await controller.checkOnStartup();
            } else {
              await controller.checkManually();
            }
            final state = container.read(appUpdateControllerProvider);
            expect(state.failure, isNull);
            final expectedVersion = includePrereleases
                ? '9.0.0'
                : hasFullRelease
                ? '0.2.0+1'
                : null;
            expect(state.pendingRelease?.version.label, expectedVersion);
            expect(store.day, automatic ? '2026-10-06' : null);
            expect(store.skippedVersions, isEmpty);
            if (expectedVersion == null) {
              expect(state.message, automatic ? null : '暂无已发布的正式版本');
            }
          },
        );
      }
    }
  }
  test(
    'checks wait for saved settings and honor later changes without restart',
    () async {
      final pending = Completer<AppSettings>();
      final settings = _SettingsRepository()..pending = pending;
      final repository = GitHubUpdateRepository(
        versionLoader: () async => _version('0.1.0+1'),
        fetcher: (_, _) async => jsonEncode([
          _jsonRelease('v9.0.0', prerelease: true),
          _jsonRelease('v0.2.0'),
        ]),
      );
      addTearDown(repository.close);
      final container = _container(
        repository,
        _CheckStore(),
        settings: settings,
      );
      final controller = container.read(appUpdateControllerProvider.notifier);
      final check = controller.checkOnStartup();
      await Future<void>.delayed(Duration.zero);
      expect(container.read(appUpdateControllerProvider).checking, isTrue);
      expect(
        container.read(appUpdateControllerProvider).pendingRelease,
        isNull,
      );
      pending.complete(AppSettings(checkPrereleaseUpdates: true));
      await check;
      expect(
        container
            .read(appUpdateControllerProvider)
            .pendingRelease
            ?.version
            .label,
        '9.0.0',
      );
      expect(
        container.read(appUpdateControllerProvider).pendingRelease?.prerelease,
        isTrue,
      );
      final preferences = container.read(settingsControllerProvider.notifier);
      await preferences.setCheckPrereleaseUpdates(false);
      await controller.checkManually();
      expect(
        container
            .read(appUpdateControllerProvider)
            .pendingRelease
            ?.version
            .label,
        '0.2.0',
      );
      await preferences.setCheckPrereleaseUpdates(true);
      await controller.checkManually();
      expect(
        container
            .read(appUpdateControllerProvider)
            .pendingRelease
            ?.version
            .label,
        '9.0.0',
      );
    },
  );
  test(
    'opted-in manual check with only drafts reports no published versions',
    () async {
      final repository = GitHubUpdateRepository(
        versionLoader: () async => _version('0.1.0+1'),
        fetcher: (_, _) async =>
            jsonEncode([_jsonRelease('v9.0.0', draft: true)]),
      );
      addTearDown(repository.close);
      final container = _container(
        repository,
        _CheckStore(),
        settings: _SettingsRepository()
          ..settings = AppSettings(checkPrereleaseUpdates: true),
      );
      await container
          .read(appUpdateControllerProvider.notifier)
          .checkManually();
      final state = container.read(appUpdateControllerProvider);
      expect(state.failure, isNull);
      expect(state.pendingRelease, isNull);
      expect(state.message, '暂无已发布的版本');
    },
  );
  test(
    'external links allow this project and reject other GitHub destinations',
    () {
      for (final uri in [
        AppUpdateLinks.repository,
        AppUpdateLinks.releases,
        _release('0.1.0+2').url,
        Uri.parse('https://www.bilibili.com/video/BV1'),
      ]) {
        expect(isAllowedExternalLink(uri), isTrue);
      }
      for (final url in [
        'https://github.com/Other/Repo',
        'http://github.com/CKopoer/BiliSail',
        'https://github.com:444/CKopoer/BiliSail',
        'https://user@github.com/CKopoer/BiliSail',
        'https://github.com/CKopoer/BiliSail?token=x',
        'https://github.com/CKopoer/BiliSail/issues',
        'https://github.com.evil.example/CKopoer/BiliSail',
      ]) {
        expect(isAllowedExternalLink(Uri.parse(url)), isFalse, reason: url);
      }
    },
  );
  test(
    'installed version uses package metadata or exact Release build override',
    () async {
      PackageInfo.setMockInitialValues(
        appName: 'BiliSail',
        packageName: 'dev.bilisail.bilisail',
        version: '9.8.7',
        buildNumber: '42',
        buildSignature: '',
      );
      const override = String.fromEnvironment('BILISAIL_RELEASE_VERSION');
      expect(
        (await loadInstalledAppVersion()).label,
        override.isEmpty ? '9.8.7+42' : override,
      );
    },
  );
  test('successful day and exact skips survive database reopening', () async {
    final directory = await Directory.systemTemp.createTemp(
      'bilisail-updates-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/updates.sqlite');
    final first = AppDatabase(NativeDatabase(file));
    await first.writeSetting('preferences.v1', '{"font":"harmonyOsSans"}');
    final store = SqliteUpdateCheckStore(first);
    final token = RequestCancellation();
    expect(await store.hasSuccessfulCheck('2026-10-06'), isFalse);
    expect(await store.claimSuccessfulDay('2026-10-06', token), isTrue);
    expect(await store.claimSuccessfulDay('2026-10-06', token), isFalse);
    await store.skipVersion(_version('1.1.1+3'));
    await store.skipVersion(_version('1.2.0-beta.1+1'));
    await first.close();
    final second = AppDatabase(NativeDatabase(file));
    addTearDown(second.close);
    final restored = SqliteUpdateCheckStore(second);
    expect(await restored.hasSuccessfulCheck('2026-10-06'), isTrue);
    expect(await restored.hasSuccessfulCheck('2026-10-07'), isFalse);
    expect(await restored.isSkipped(_version('v1.1.1+3')), isTrue);
    expect(await restored.isSkipped(_version('1.2.0-beta.1+1')), isTrue);
    expect(await restored.isSkipped(_version('1.1.1+4')), isFalse);
    expect(await restored.isSkipped(_version('1.1.1+2')), isFalse);
    expect(await restored.isSkipped(_version('1.2.0+1')), isFalse);
    expect(
      await second.readSetting('preferences.v1'),
      '{"font":"harmonyOsSans"}',
    );
    expect(second.schemaVersion, 4);
  });
  test(
    'cancellation during the date write rolls back the daily limit',
    () async {
      final token = RequestCancellation();
      final database = _CancelOnWriteDatabase(token);
      addTearDown(database.close);
      final store = SqliteUpdateCheckStore(database);
      const day = '2026-10-06';
      await expectLater(
        store.claimSuccessfulDay(day, token),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.cancelled,
          ),
        ),
      );
      expect(await store.hasSuccessfulCheck(day), isFalse);
      expect(
        await store.claimSuccessfulDay(day, RequestCancellation()),
        isTrue,
      );
    },
  );
  test('legacy attempts and prompts do not suppress new checks', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.writeSetting('app_update.last_startup_day.v1', '2026-10-06');
    await database.writeSetting(
      'app_update.last_prompted_version.v1',
      '1.1.1+4',
    );
    final store = SqliteUpdateCheckStore(database);
    final repository = _UpdateRepository()..release = _release('1.1.1+4');
    final controller = _container(
      repository,
      store,
    ).read(appUpdateControllerProvider.notifier);
    await controller.checkOnStartup();
    expect(controller.takePendingRelease()?.version.label, '1.1.1+4');
    expect(await store.hasSuccessfulCheck('2026-10-06'), isTrue);
    expect(await store.isSkipped(_version('1.1.1+4')), isFalse);
  });
  test(
    'failed automatic checks retry on restart until one succeeds per local day',
    () async {
      final repository = _UpdateRepository()
        ..error = const AppFailure(AppFailureKind.network, '网络错误');
      final store = _CheckStore();
      final today = DateTime(2026, 10, 6, 23, 59);
      final first = _container(repository, store, now: today);
      final controller = first.read(appUpdateControllerProvider.notifier);
      await controller.checkOnStartup();
      await controller.checkOnStartup();
      expect(first.read(appUpdateControllerProvider).message, isNull);
      expect(repository.calls, 1);
      expect(store.day, isNull);
      repository.error = null;
      for (var i = 0; i < 2; i++) {
        final restarted = _container(repository, store, now: today);
        await restarted
            .read(appUpdateControllerProvider.notifier)
            .checkOnStartup();
        expect(repository.calls, 2);
        expect(store.day, '2026-10-06');
      }
      final tomorrow = _container(
        repository,
        store,
        now: DateTime(2026, 10, 7),
      );
      await tomorrow
          .read(appUpdateControllerProvider.notifier)
          .checkOnStartup();
      expect(repository.calls, 3);
      expect(store.day, '2026-10-07');
    },
  );
  test('manual check bypasses daily limit and does not treat old versions as updates', () async {
    final repository = _UpdateRepository()..release = _release('0.1.0+1');
    final container = _container(repository, _CheckStore()..day = '2026-10-06');
    final controller = container.read(appUpdateControllerProvider.notifier);
    await controller.checkOnStartup();
    await controller.checkManually();
    expect(repository.calls, 1);
    expect(
      container.read(appUpdateControllerProvider).message,
      contains('最新版本'),
    );
    expect(container.read(appUpdateControllerProvider).pendingRelease, isNull);
    repository.release = _release('0.0.9+99');
    await controller.checkManually();
    expect(container.read(appUpdateControllerProvider).pendingRelease, isNull);
    repository.release = null;
    await controller.checkManually();
    expect(container.read(appUpdateControllerProvider).message, '暂无已发布的正式版本');
  });
  test(
    'manual checks always show a skipped update without clearing its skip',
    () async {
      final repository = _UpdateRepository(installed: '1.1.1+3')
        ..release = _release('1.1.1+4');
      final store = _CheckStore()..skippedVersions.add('1.1.1+4');
      final container = _container(repository, store);
      final controller = container.read(appUpdateControllerProvider.notifier);
      await controller.checkOnStartup();
      expect(
        container.read(appUpdateControllerProvider).pendingRelease,
        isNull,
      );
      expect(store.day, '2026-10-06');
      for (var i = 0; i < 2; i++) {
        await controller.checkManually();
        expect(controller.takePendingRelease()?.version.label, '1.1.1+4');
        expect(
          container.read(appUpdateControllerProvider).message,
          '发现新版本 1.1.1+4',
        );
      }
      expect(repository.calls, 3);
      expect(store.skippedVersions, {'1.1.1+4'});
    },
  );
  test('manual check joining a pending skip lookup still prompts', () async {
    final pending = Completer<bool>();
    final repository = _UpdateRepository()..release = _release('1.1.1+4');
    final store = _CheckStore()..pendingSkipLookup = pending;
    final container = _container(repository, store);
    final controller = container.read(appUpdateControllerProvider.notifier);
    final automatic = controller.checkOnStartup();
    await Future<void>.delayed(Duration.zero);
    final manual = controller.checkManually();
    expect(identical(automatic, manual), isTrue);
    pending.complete(true);
    await manual;
    expect(controller.takePendingRelease()?.version.label, '1.1.1+4');
    expect(store.day, '2026-10-06');
    expect(repository.calls, 1);
  });
  test(
    'manual check shares the automatic request and surfaces its failure',
    () async {
      final pending = Completer<AppRelease?>();
      final repository = _UpdateRepository()..pending = pending;
      final container = _container(repository, _CheckStore());
      final controller = container.read(appUpdateControllerProvider.notifier);
      final automatic = controller.checkOnStartup();
      await Future<void>.delayed(Duration.zero);
      final manual = controller.checkManually();
      expect(identical(automatic, manual), isTrue);
      pending.completeError(
        const AppFailure(AppFailureKind.rateLimited, 'GitHub 请求受限'),
      );
      await manual;
      expect(repository.calls, 1);
      expect(
        container.read(appUpdateControllerProvider).failure,
        AppFailureKind.rateLimited,
      );
      expect(
        container.read(appUpdateControllerProvider).message,
        'GitHub 请求受限',
      );
    },
  );
  test('dispose cancels requests and prevents late prompts', () async {
    final repository = _UpdateRepository()..pending = Completer<AppRelease?>();
    final container = ProviderContainer(
      overrides: [
        appUpdateRepositoryProvider.overrideWithValue(repository),
        settingsRepositoryProvider.overrideWithValue(_SettingsRepository()),
      ],
    );
    final operation = container
        .read(appUpdateControllerProvider.notifier)
        .checkManually();
    await Future<void>.delayed(Duration.zero);
    container.dispose();
    expect(repository.cancellation?.isCancelled, isTrue);
    repository.pending?.complete(_release('9.0.0'));
    await operation;
  });
  testWidgets(
    'deadline cancels check and a late result cannot restore a prompt',
    (tester) async {
      final repository = _UpdateRepository()
        ..pending = Completer<AppRelease?>();
      final container = _container(repository, _CheckStore());
      final operation = container
          .read(appUpdateControllerProvider.notifier)
          .checkManually();
      await tester.pump();
      await tester.pump(const Duration(seconds: 21));
      await operation;
      expect(repository.cancellation?.isCancelled, isTrue);
      expect(
        container.read(appUpdateControllerProvider).failure,
        AppFailureKind.timeout,
      );
      repository.pending?.complete(_release('9.0.0'));
      await tester.pump();
      expect(
        container.read(appUpdateControllerProvider).pendingRelease,
        isNull,
      );
    },
  );
  testWidgets(
    'late skip lookup cannot prompt or consume the day after timeout',
    (tester) async {
      final pending = Completer<bool>();
      final repository = _UpdateRepository()..release = _release('1.1.1+3');
      final store = _CheckStore()..pendingSkipLookup = pending;
      final container = _container(repository, store);
      final operation = container
          .read(appUpdateControllerProvider.notifier)
          .checkOnStartup();
      await tester.pump();
      await tester.pump(const Duration(seconds: 21));
      await operation;
      expect(repository.cancellation?.isCancelled, isTrue);
      pending.complete(false);
      await tester.pump();
      expect(
        container.read(appUpdateControllerProvider).pendingRelease,
        isNull,
      );
      expect(container.read(appUpdateControllerProvider).message, isNull);
      expect(store.day, isNull);
      final restarted = _container(repository, store);
      await restarted
          .read(appUpdateControllerProvider.notifier)
          .checkOnStartup();
      expect(
        restarted.read(appUpdateControllerProvider).pendingRelease,
        isNotNull,
      );
      expect(store.day, '2026-10-06');
    },
  );
  testWidgets('only explicit skips suppress reminders across days and builds', (
    tester,
  ) async {
    final repository = _UpdateRepository(installed: '1.1.1+2');
    final store = _CheckStore();
    final opened = <Uri>[];
    final launches = [
      (6, '1.1.1+2', null),
      (7, '1.1.1+3', '稍后再说'),
      (7, '1.1.1+3', null),
      (8, '1.1.1+3', '跳过此版本'),
      (9, '1.1.1+3', null),
      (10, '1.1.1+4', '前往 Release'),
      (11, '1.1.1+4', '跳过此版本'),
      (12, '1.1.1+4', null),
      (13, '1.1.1+3', null),
      (14, '1.1.2+0', '稍后再说'),
    ];
    for (final (day, version, action) in launches) {
      repository.release = _release(version);
      await tester.pumpWidget(
        _app(repository, store, opened, now: DateTime(2026, 10, day)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(AlertDialog),
        action != null ? findsOneWidget : findsNothing,
        reason: 'day $day: $version',
      );
      if (action != null) {
        expect(find.text('发现新版本 $version'), findsOneWidget);
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(repository.calls, launches.length - 1);
    expect(store.skippedVersions, {'1.1.1+3', '1.1.1+4'});
    expect(opened, [_release('1.1.1+4').url]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('dismissal and failed skips do not silence the next day', (
    tester,
  ) async {
    final repository = _UpdateRepository()..release = _release('1.1.1+3');
    final store = _CheckStore()..failSkip = true;
    for (var day = 6; day <= 8; day++) {
      await tester.pumpWidget(
        _app(repository, store, [], now: DateTime(2026, 10, day)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      if (day == 7) {
        await tester.tap(find.text('跳过此版本'));
        await tester.pumpAndSettle();
        expect(find.text('无法保存跳过记录，下次仍会提醒'), findsOneWidget);
      } else {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(store.skippedVersions, isEmpty);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'startup prompt appears outside settings and opens exact Release only on click',
    (tester) async {
      final repository = _UpdateRepository()
        ..release = _release('0.1.0+2', notes: '修复播放问题', prerelease: true);
      final opened = <Uri>[];
      await tester.pumpWidget(_app(repository, _CheckStore(), opened));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 0.1.0+2'), findsOneWidget);
      expect(find.text('修复播放问题'), findsOneWidget);
      expect(opened, isEmpty);
      expect(repository.calls, 1);
      await tester.tap(find.text('前往 Release'));
      await tester.pumpAndSettle();
      expect(opened, [_release('0.1.0+2').url]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  group('update dialog actions', () {
    setUpAll(loadDouyinSansTestFont);

    for (final (label, release) in [
      ('with download', _downloadable()),
      ('without download', _release('0.2.0')),
    ]) {
      testWidgets('wrap as needed $label', (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          _app(
            _UpdateRepository()..release = release,
            _CheckStore(),
            [],
            files: _UpdateFiles(),
            theme: BiliTheme.light(),
          ),
        );
        await tester.pumpAndSettle();

        for (final width in [404.0, 360.0, 320.0, 800.0]) {
          tester.view.physicalSize = Size(width, 821);
          await tester.pumpAndSettle();
          final later = tester.getCenter(find.text('稍后再说').hitTestable());
          final skip = tester.getCenter(find.text('跳过此版本').hitTestable());
          final open = tester.getCenter(find.text('前往 Release').hitTestable());
          expect(skip.dy, later.dy, reason: 'width $width');
          expect(skip.dx, greaterThan(later.dx));
          if (width == 320) {
            expect(open.dy, greaterThan(skip.dy));
          } else {
            expect(open.dy, skip.dy, reason: 'width $width');
            expect(open.dx, greaterThan(skip.dx));
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'Markdown release notes fit narrow windows with large text: $brightness',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 640);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final repository = _UpdateRepository()
          ..release = _release(
            '0.2.0',
            notes:
                '''
## 更新亮点

改进**播放器**和更新面板。

- 修复播放
- 支持 `Markdown`

1. 下载新版
2. 覆盖安装

- [x] 支持格式

> 保留现有设置

| 平台 | 说明 |
| --- | --- |
| Windows | ${'long-table-cell-' * 12} |

```sh
${'long-code-line-' * 20}
```

说明末尾
''',
          );
        final opened = <Uri>[];
        await tester.pumpWidget(
          _app(
            repository,
            _CheckStore(),
            opened,
            theme: ThemeData(brightness: brightness),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('更新亮点'), findsOneWidget);
        expect(find.text('改进播放器和更新面板。'), findsOneWidget);
        expect(find.text('修复播放'), findsOneWidget);
        expect(find.text('支持 Markdown'), findsOneWidget);
        expect(find.text('覆盖安装'), findsOneWidget);
        expect(find.text('保留现有设置'), findsOneWidget);
        expect(find.byIcon(Icons.check_box), findsOneWidget);
        expect(find.byType(Table), findsOneWidget);
        expect(find.text(repository.release!.notes), findsNothing);
        final horizontalScrollables = find.byWidgetPredicate(
          (widget) => widget is Scrollable && widget.axis == Axis.horizontal,
        );
        expect(horizontalScrollables, findsNWidgets(2));
        for (final state in tester.stateList<ScrollableState>(
          horizontalScrollables,
        )) {
          expect(state.position.maxScrollExtent, greaterThan(0));
        }
        await tester.ensureVisible(find.text('说明末尾'));
        await tester.pumpAndSettle();
        expect(find.text('说明末尾').hitTestable(), findsOneWidget);
        final skip = tester.getCenter(find.text('跳过此版本').hitTestable());
        expect(skip.dy, tester.getCenter(find.text('稍后再说')).dy);
        expect(
          tester.getCenter(find.text('前往 Release').hitTestable()).dy,
          greaterThan(skip.dy),
        );
        await tester.tap(find.text('稍后再说'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(opened, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('Markdown links open only on tap and reject local schemes', (
    tester,
  ) async {
    final repository = _UpdateRepository()
      ..release = _release(
        '0.2.0',
        notes: '''
[查看提交](https://github.com/CKopoer/BiliSail/compare/v0.1.0...v0.2.0)

[查看问题](/CKopoer/BiliSail/issues/123)

[本地文件](file:///private.txt)

[脚本链接](javascript:alert(1))
''',
      );
    final opened = <Uri>[];
    await tester.pumpWidget(_app(repository, _CheckStore(), opened));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.tap(find.text('查看提交'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看问题'));
    await tester.pumpAndSettle();
    expect(opened, [
      Uri.parse('https://github.com/CKopoer/BiliSail/compare/v0.1.0...v0.2.0'),
      Uri.parse('https://github.com/CKopoer/BiliSail/issues/123'),
    ]);
    for (final label in ['本地文件', '脚本链接']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(opened, hasLength(2));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Markdown browser failure shows a notice', (tester) async {
    final repository = _UpdateRepository()
      ..release = _release('0.2.0', notes: '[查看文档](https://docs.flutter.dev)');
    await tester.pumpWidget(
      _app(repository, _CheckStore(), [], openSucceeds: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看文档'));
    await tester.pumpAndSettle();
    expect(find.text('无法打开浏览器，请稍后重试'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Markdown images cannot load files or bundled assets', (
    tester,
  ) async {
    final repository = _UpdateRepository()
      ..release = _release(
        '0.2.0',
        notes: '''
![本地图片](file:///private.png)

![内置资源](resource:assets/private.png)
''',
      );
    await tester.pumpWidget(_app(repository, _CheckStore(), []));
    await tester.pumpAndSettle();
    expect(find.text('本地图片'), findsOneWidget);
    expect(find.text('内置资源'), findsOneWidget);
    expect(find.byType(AppNetworkImage), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'mirrored notes show their source without loading remote images',
    (tester) async {
      final repository = _UpdateRepository()
        ..release = AppRelease(
          version: _version('0.2.0'),
          url: AppUpdateLinks.releases,
          metadataMirror: 'https://proxy.example/base/',
          notes: '![远程图片](https://example.org/image.png)',
        );
      await tester.pumpWidget(_app(repository, _CheckStore(), []));
      await tester.pumpAndSettle();
      expect(find.textContaining('proxy.example'), findsOneWidget);
      expect(find.text('远程图片'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final notes in ['', ' \n ']) {
    testWidgets('empty release notes retain the download hint: "$notes"', (
      tester,
    ) async {
      final repository = _UpdateRepository()
        ..release = _release('0.2.0', notes: notes);
      await tester.pumpWidget(_app(repository, _CheckStore(), []));
      await tester.pumpAndSettle();
      expect(find.text('新版本已发布，可前往 Release 页面查看详情并下载。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'about links, loading control and manual prompt fit a narrow window',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<AppRelease?>();
      final repository = _UpdateRepository()..pending = pending;
      final opened = <Uri>[];
      await tester.pumpWidget(
        _app(
          repository,
          _CheckStore()
            ..day = '2026-10-06'
            ..skippedVersions.add('0.2.0'),
          opened,
          home: const Scaffold(
            body: SettingsScreen(category: SettingsCategory.about),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0.1.0+1'), findsOneWidget);
      expect(find.text('https://github.com/CKopoer/BiliSail'), findsOneWidget);
      expect(find.textContaining('Huawei'), findsNothing);
      expect(find.textContaining('阿里巴巴'), findsNothing);
      expect(opened, isEmpty);
      await tester.tap(find.text('在 GitHub 上点亮 Star'));
      await tester.pumpAndSettle();
      expect(opened, [AppUpdateLinks.repository]);
      await tester.tap(find.text('检查更新'));
      await tester.pump();
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '正在检查更新…'),
      );
      expect(button.onPressed, isNull);
      pending.complete(_release('0.2.0', notes: '更新说明\n' * 150));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('发现新版本 0.2.0'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('稍后再说'));
      await tester.pumpAndSettle();
      expect(opened, [AppUpdateLinks.repository]);
      expect(repository.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Star link keeps the project address visible on launch failure', (
    tester,
  ) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      _app(
        _UpdateRepository(),
        _CheckStore()..day = '2026-10-06',
        opened,
        openSucceeds: false,
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: SettingsScreen(category: SettingsCategory.about),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final star = find.text('在 GitHub 上点亮 Star');
    await tester.ensureVisible(star);
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(opened, [AppUpdateLinks.repository]);
    expect(find.text('无法打开浏览器，请复制 GitHub 地址访问'), findsOneWidget);
    expect(find.text(AppUpdateLinks.repository.toString()), findsOneWidget);
  });
  testWidgets(
    'automatic failure is quiet and browser failure shows useful notice',
    (tester) async {
      final repository = _UpdateRepository()
        ..error = const AppFailure(AppFailureKind.network, '检查更新失败');
      final opened = <Uri>[];
      await tester.pumpWidget(_app(repository, _CheckStore(), opened));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('检查更新失败'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      repository.error = null;
      repository.release = _release('0.2.0');
      await tester.pumpWidget(
        _app(repository, _CheckStore(), opened, openSucceeds: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('前往 Release'));
      await tester.pumpAndSettle();
      expect(find.text('无法打开浏览器，请在关于页查看 GitHub 地址'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

AppRelease _downloadable() => AppRelease(
  version: _version('1.2.3+4'),
  url: AppUpdateLinks.releases,
  assets: [
    UpdateAsset(
      id: 1,
      releaseId: 2,
      name: 'app.apk',
      url: Uri.https('github.com', '/app.apk'),
      size: 100,
      digest: 'test',
      format: UpdateFormat.apk,
      target: (arch: 'arm64', formats: [UpdateFormat.apk], saveOnly: false),
    ),
  ],
);

final class _UpdateFiles implements UpdateFiles {
  final complete = Completer<String>();
  int calls = 0, installs = 0;
  String? mirror;
  RequestCancellation? token;
  @override
  Future<String> download(
    UpdateAsset asset,
    String source,
    RequestCancellation cancellation,
    void Function(int) onProgress,
  ) {
    calls++;
    mirror = source;
    token = cancellation;
    return complete.future;
  }

  @override
  Future<String?> open(
    UpdateAsset asset,
    String path, {
    required bool save,
  }) async {
    installs++;
    return '已交给系统';
  }
}

final class _UpdateRepository implements AppUpdateRepository {
  _UpdateRepository({this.installed = '0.1.0+1'});

  final String installed;
  AppRelease? release;
  AppFailure? error;
  Completer<AppRelease?>? pending;
  RequestCancellation? cancellation;
  int calls = 0;
  final requestedPrereleases = <bool>[];
  @override
  Future<AppVersion> installedVersion() async => _version(installed);
  @override
  Future<AppRelease?> latestRelease(
    RequestCancellation token, {
    bool includePrereleases = false,
    String mirror = '',
  }) async {
    calls++;
    requestedPrereleases.add(includePrereleases);
    cancellation = token;
    if (pending case final result?) return result.future;
    if (error case final failure?) throw failure;
    return release;
  }
}

final class _CancelOnWriteDatabase extends AppDatabase {
  _CancelOnWriteDatabase(this.token) : super(NativeDatabase.memory());
  final RequestCancellation token;

  @override
  Future<void> writeSetting(String key, String value) async {
    await super.writeSetting(key, value);
    token.cancel();
  }
}

final class _CheckStore implements UpdateCheckStore {
  String? day;
  final skippedVersions = <String>{};
  Completer<bool>? pendingSkipLookup;
  bool failSkip = false;

  @override
  Future<bool> hasSuccessfulCheck(String value) async => value == day;

  @override
  Future<bool> claimSuccessfulDay(
    String value,
    RequestCancellation cancellation,
  ) async {
    if (value == day || cancellation.isCancelled) return false;
    day = value;
    return true;
  }

  @override
  Future<bool> isSkipped(AppVersion version) async {
    if (pendingSkipLookup case final result?) return result.future;
    return skippedVersions.contains(version.label);
  }

  @override
  Future<void> skipVersion(AppVersion version) async {
    if (failSkip) {
      throw const AppFailure(AppFailureKind.storage, '无法保存跳过记录，下次仍会提醒');
    }
    skippedVersions.add(version.label);
  }
}

final class _FontMigration implements FontMigrationStore {
  _FontMigration(this.pending);
  Set<MigratedFont> pending;
  int shown = 0;

  @override
  Future<Set<MigratedFont>> pendingFontMigration() async => pending;
  @override
  Future<void> markFontMigrationShown() async {
    shown++;
    pending = const {};
  }
}

final class _SettingsRepository implements SettingsRepository {
  AppSettings settings = const AppSettings.defaults();
  Completer<AppSettings>? pending;
  bool failSave = false;
  @override
  Future<AppSettings> load() async => pending?.future ?? settings;
  @override
  Future<void> save(AppSettings value) async {
    if (failSave) throw StateError('disk');
    settings = value;
  }
}
