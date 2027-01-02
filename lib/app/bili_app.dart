import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:bili_player/bili_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as path;

import '../core/input/shortcut_dispatcher.dart';
import '../core/platform/android_playback_links.dart';
import '../core/presentation/television_scope.dart';
import 'android_interface_host.dart';
import 'clipboard_link_host.dart';
import '../shared/ui/app_dialog.dart';
import '../shared/ui/full_text_tooltip.dart';
import '../shared/ui/responsive_layout_scope.dart';
import '../shared/ui/app_transitions.dart';
import '../core/platform/desktop_window_chrome.dart';
import '../core/platform/detached_playback_window.dart';
import '../core/platform/window_service.dart';
import '../core/platform/windows_media_controls.dart';
import '../features/auth/application/auth_controller.dart';
import '../features/downloads/domain/download_models.dart';
import '../features/downloads/presentation/download_dialog.dart';
import '../features/auth/presentation/account_button.dart';
import '../features/feed/application/feed_controller.dart';
import '../features/feed/application/watch_later_removal_controller.dart';
import '../features/messages/application/messages_controller.dart';
import '../features/search/application/search_controller.dart';
import '../features/video/application/video_controller.dart';
import '../features/video/application/video_card_controller.dart';
import '../features/video/application/watch_later_queue_registry.dart';
import '../features/video/application/video_actions_controller.dart';
import '../features/video/presentation/video_actions_bar.dart';
import '../features/video/presentation/video_danmaku_composer.dart';
import '../features/video/presentation/video_comments_panel.dart';
import '../features/pgc/domain/pgc_repository.dart';
import '../features/pgc/presentation/pgc_danmaku_composer.dart';
import '../features/live/presentation/live_player_danmaku.dart';
import '../features/live/presentation/live_danmaku_composer.dart';
import '../features/playback/domain/content_playback.dart';
import '../domain/video.dart';
import '../features/video/application/video_extras_controller.dart';
import '../features/library/application/library_controller.dart';
import '../features/playback/presentation/playback_panel.dart';
import '../features/playback/application/playback_session.dart';
import '../features/playback/presentation/playback_snapshot_builder.dart';
import '../features/settings/application/settings_controller.dart';
import '../features/settings/presentation/app_update_host.dart';
import '../features/settings/domain/app_settings.dart';
import '../shared/ui/app_notice.dart';
import '../shared/ui/video_card_interaction_scope.dart';
import '../shared/ui/live_card_preview_scope.dart';
import '../features/live/application/live_card_preview_controller.dart';
import '../shared/ui/smooth_scroll_behavior.dart';
import '../core/presentation/app_input_host.dart';
import '../core/presentation/android_system_ui.dart';
import '../core/presentation/window_orientation_host.dart';
import '../features/feed/application/recommendation_reporter.dart';
import 'shortcut_coordinator.dart';
import 'image_cache_binding.dart';
import 'interface_scale.dart';
import 'dependencies.dart';
import 'shell.dart' show WorkspacePageNavigation;
import 'startup_wait.dart';
import 'router.dart';
import 'workspace_navigation.dart';
import 'theme.dart';
import 'workspace_playback_window.dart';

class BiliApp extends ConsumerStatefulWidget {
  const BiliApp({
    super.key,
    required this.dependencies,
    this.automaticInterfaceScale = 1,
    this.videoComposition = const FlutterVideoCompositionAdapter(),
  });
  final AppDependencies dependencies;
  final double automaticInterfaceScale;
  final VideoCompositionAdapter videoComposition;
  @override
  ConsumerState<BiliApp> createState() => _BiliAppState();
}

VideoDetail _episodeDetail(PgcSeason season, PgcEpisode episode) => VideoDetail(
  summary: VideoSummary(
    id: VideoId(episode.bvid ?? ''),
    title: '${season.title} · ${episode.displayTitle}',
    coverUrl: (episode.coverUrl ?? season.coverUrl)?.toString() ?? '',
    author: season.instructor ?? season.title,
    duration: episode.duration ?? Duration.zero,
  ),
  description: season.description,
  aid: episode.aid,
  parts: [
    VideoPart(
      cid: episode.cid ?? '',
      courseEpisodeId: season.course ? episode.episodeId : null,
      page: 1,
      title: episode.displayTitle,
      duration: episode.duration ?? Duration.zero,
    ),
  ],
);

class _BiliAppState extends ConsumerState<BiliApp> {
  late final GoRouter _router;
  late final _input = ShortcutCoordinator(onBossKey: _hideForBossKey);
  late final AppLifecycleListener _lifecycle;
  bool _hidingForBossKey = false;

  Future<CommandOutcome> _hideForBossKey() async {
    final dependencies = widget.dependencies;
    if (!dependencies.window.hasDesktopWindow) return CommandOutcome.noOp;
    if (_hidingForBossKey) return CommandOutcome.busy;
    _hidingForBossKey = true;
    try {
      await Future.wait([
        dependencies.playback.pauseAll(),
        dependencies.playbackWindow.hideForBossKey(dependencies.window),
      ]);
      return CommandOutcome.completed;
    } finally {
      _hidingForBossKey = false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (WindowsMediaControls.isSupported) {
      // Wait for the saved preference before publishing even the first title.
      ref.listenManual(
        settingsControllerProvider.select((s) => s.value?.windowsMediaControls),
        (_, enabled) => widget.dependencies.playback.setSystemMediaEnabled(
          enabled ?? false,
        ),
        fireImmediately: true,
      );
    }
    _router = createBiliRouter(
      onExitRequested: widget.dependencies.close,
      onActivateBrowser: () => unawaited(widget.dependencies.window.activate()),
      onWindowTitleChanged: widget.dependencies.window.setTitle,
      playbackWindowBuilder: DetachedPlaybackWindow.isSupported
          ? (
              context, {
              required child,
              required playback,
              required playbackTitle,
              required keepPlaybackMounted,
              required activationToken,
              required onClose,
              required onBack,
              required onHome,
              required onError,
            }) => DesktopPlaybackWindow(
              title: playbackTitle,
              keepPlaybackMounted: keepPlaybackMounted,
              controller: widget.dependencies.playbackWindow,
              waitForPlaybackRelease:
                  widget.dependencies.playback.drainReleases,
              activationToken: activationToken,
              onCloseRequested: onClose,
              onError: onError,
              wrapPlaybackView: (child) => InterfaceScale(child: child),
              playback: playback == null
                  ? null
                  : WorkspacePlaybackWindow(
                      title: playbackTitle,
                      theme: Theme.of(context),
                      wheelScrollAnimation: SmoothScrollScope.animationOf(
                        context,
                      ),
                      wheelDampingRatio: SmoothScrollScope.dampingRatioOf(
                        context,
                      ),
                      chromiumScrollCurve:
                          SmoothScrollScope.maybeOf(context)?.chromiumCurve ??
                          ChromiumScrollCurve.easeInOut,
                      wheelScrollDistanceMultiplier:
                          SmoothScrollScope.maybeOf(context)
                              ?.distanceMultiplier ??
                          1,
                      wheelScrollDurationMultiplier:
                          SmoothScrollScope.maybeOf(context)
                              ?.durationMultiplier ??
                          defaultWheelScrollDurationMultiplier,
                      responsiveLayout:
                          (ref.read(settingsControllerProvider).value ??
                                  ref.read<AppSettings>(
                                    settingsDefaultsProvider,
                                  ))
                              .responsiveLayout,
                      shortcuts:
                          (ref.read(settingsControllerProvider).value ??
                                  ref.read<AppSettings>(
                                    settingsDefaultsProvider,
                                  ))
                              .shortcuts,
                      onClose: onClose,
                      onBossKey: _hideForBossKey,
                      onBack: onBack,
                      onHome: onHome,
                      onActivateBrowser: () =>
                          unawaited(widget.dependencies.window.activate()),
                      child: playback,
                    ),
              child: child,
            )
          : null,
      inputObserver: _input.routes,
      onOpenDownloadDirectory: widget.dependencies.files.canOpenDirectory
          ? widget.dependencies.files.openDirectory
          : null,
      allowCustomDownloadDirectory:
          widget.dependencies.files.canChooseDownloadDirectory,
      downloadCoverProvider: (task) =>
          FileImage(File(path.join(task.directory, 'cover.img'))),
      onDownloadSeason: (context, season, selected) {
        final settings =
            ref.read(settingsControllerProvider).value ??
            ref.read<AppSettings>(settingsDefaultsProvider);
        final items = DownloadItem.fromSeason(season);
        final current = items
            .where((item) => item.episodeId == selected?.episodeId)
            .firstOrNull;
        unawaited(
          showDownloadDialog(
            context,
            items: items,
            initialKey: current?.key,
            initialSelection: DownloadSelection(
              quality: settings.preferredQuality,
              codec: settings.preferredVideoCodec,
              output: DownloadOutput.mp4,
            ),
          ),
        );
      },
      offlinePlayerBuilder: (context, task) => Consumer(
        builder: (context, ref, _) {
          final settings =
              ref.watch(settingsControllerProvider).value ??
              ref.read<AppSettings>(settingsDefaultsProvider);
          return PlaybackPanel(
            detail: VideoDetail(
              summary: task.item.video,
              description: task.item.work?.description ?? '',
              parts: [task.item.part],
              aid: task.item.aid,
            ),
            part: task.item.part,
            target: OfflinePlaybackTarget(
              task.id,
              episodeId: task.item.episodeId,
            ),
            title: '${task.item.video.title} · ${task.item.part.title}',
            settings: settings,
            window:
                WindowServiceScope.maybeOf(context) ??
                widget.dependencies.window,
            onToggleComments: () => ref
                .read(settingsControllerProvider.notifier)
                .setDanmakuEnabled(!settings.danmakuEnabled),
          );
        },
      ),
      pgcPlayerBuilder: (context, season, episode) => Consumer(
        builder: (context, ref, _) {
          final settings =
              ref.watch(settingsControllerProvider).value ??
              ref.read<AppSettings>(settingsDefaultsProvider);
          final detail = _episodeDetail(season, episode);
          return PlaybackPanel(
            detail: detail,
            part: detail.parts.first,
            target: season.course
                ? CoursePlaybackTarget(
                    episode.episodeId,
                    detail.parts.first.cid,
                    seasonId: season.seasonId,
                  )
                : PgcPlaybackTarget(
                    episode.episodeId,
                    cid: episode.cid,
                    seasonId: season.id.value,
                    isAnimation: season.type == 1 || season.type == 4,
                  ),
            title: '${season.title} · ${episode.displayTitle}',
            settings: settings,
            danmakuComposerBuilder: (context) => PgcDanmakuComposer(
              episode: episode,
              onLogin: () => showAppDialog<void>(
                context: context,
                builder: (_) => const AccountDialog(),
              ),
            ),
            window:
                WindowServiceScope.maybeOf(context) ??
                widget.dependencies.window,
            onToggleComments: () => ref
                .read(settingsControllerProvider.notifier)
                .setDanmakuEnabled(!settings.danmakuEnabled),
          );
        },
      ),
      pgcCommentsBuilder: (context, season, episode) => VideoCommentsPanel(
        detail: _episodeDetail(season, episode),
        target: season.commentTarget(episode),
        onOpenUser: (user) => context.go('/user/${user.value}'),
        onLogin: () => showAppDialog<void>(
          context: context,
          builder: (_) => const AccountDialog(),
        ),
      ),
      livePlayerBuilder: (context, playbackId, room) => Consumer(
        builder: (context, ref, _) {
          final requestedId =
              LiveDanmakuRoomScope.requestedIdOf(context) ?? playbackId;
          final settings =
              ref.watch(settingsControllerProvider).value ??
              ref.read<AppSettings>(settingsDefaultsProvider);
          return PlaybackSnapshotBuilder(
            snapshots: ref.watch(playbackSessionProvider).snapshots,
            select: (snapshot) => snapshot.generation,
            builder: (context, snapshot) => LivePlayerDanmaku(
              streamGeneration: snapshot.generation,
              roomId: requestedId,
              settings: settings,
              builder: (context, overlay) => PlaybackPanel(
                // Both room APIs accept short IDs. Keep the session identity stable
                // when the independent room metadata supplies its canonical ID.
                target: LivePlaybackTarget(playbackId.value),
                title: room?.title ?? '直播间',
                danmakuComposerBuilder: (context) => LiveDanmakuComposer(
                  roomId: requestedId,
                  playerStyle: true,
                  onLogin: () => showAppDialog<void>(
                    context: context,
                    builder: (_) => const AccountDialog(),
                  ),
                ),
                settings: settings,
                danmakuOverlayBuilder: (_) => overlay,
                window:
                    WindowServiceScope.maybeOf(context) ??
                    widget.dependencies.window,
                onToggleComments: () => ref
                    .read(settingsControllerProvider.notifier)
                    .setDanmakuEnabled(!settings.danmakuEnabled),
              ),
            ),
          );
        },
      ),
      liveComposerBuilder: (context, roomId, {required compact}) =>
          LiveDanmakuComposer(
            compact: compact,
            roomId: roomId,
            onLogin: () => showAppDialog<void>(
              context: context,
              builder: (_) => const AccountDialog(),
            ),
          ),
      accountBuilder: (context) => AccountButton(
        onOpenUser: (user) => context.go('/user/${user.value}'),
        onNavigate: (path) => context.go(
          path == '/settings'
              ? settingsFromLocation(
                  WorkspacePageNavigation.maybeOf(context)?.location ??
                      GoRouterState.of(context).uri,
                )
              : path,
        ),
      ),
      actionsBuilder: (context, detail, part) => VideoActionsBar(
        onDownload: () => _downloadVideo(context, detail, part),
      ),
      menuBuilder: (context, detail, part) => VideoActionsBar(
        onDownload: () => _downloadVideo(context, detail, part),
        menuOnly: true,
        onOpenStory: detail.isInteractive
            ? null
            : () {
                final session = ProviderScope.containerOf(
                  context,
                  listen: false,
                ).read(playbackSessionProvider);
                final current =
                    session.detail?.summary.id == detail.summary.id &&
                    session.part?.cid == part.cid;
                final page = WorkspacePageNavigation.maybeOf(context);
                final id = detail.summary.id.value;
                final original = page?.location ?? Uri(path: '/video/$id');
                final progress = current
                    ? session.snapshots.value.position.inMilliseconds.toString()
                    : null;
                final origin = original.replace(
                  queryParameters: {
                    ...original.queryParameters,
                    'cid': part.cid,
                    'start_progress': ?progress,
                  },
                );
                final story = Uri(
                  path: '/story/$id',
                  queryParameters: {
                    'cid': part.cid,
                    'aid': ?detail.aid,
                    'start_progress': ?progress,
                    'returnTo': origin.toString(),
                    'recommendation':
                        ?original.queryParameters['recommendation'],
                  },
                );
                if (page != null) {
                  page.navigate(story);
                } else {
                  context.go(story.toString());
                }
              },
        onReload: () {
          ref.invalidate(relatedVideosProvider(detail.summary.id));
          final pageContainer = ProviderScope.containerOf(
            context,
            listen: false,
          );
          pageContainer.invalidate(videoTagsProvider(detail.summary.id));
          final session = pageContainer.read(playbackSessionProvider);
          if (session.detail?.summary.id == detail.summary.id &&
              session.part?.playbackKey == part.playbackKey) {
            unawaited(session.retry());
          }
        },
      ),
      windowControlsBuilder: widget.dependencies.window.hasCustomTitleBar
          ? (_) => const DesktopWindowControls()
          : null,
      dragRegionBuilder: widget.dependencies.window.hasCustomTitleBar
          ? (_, child) => DesktopDragRegion(child: child)
          : null,
      playerBuilder: (context, detail, part) => Consumer(
        builder: (context, ref, _) {
          final settings =
              ref.watch(settingsControllerProvider).value ??
              ref.read<AppSettings>(settingsDefaultsProvider);
          return PlaybackPanel(
            detail: detail,
            part: part,
            settings: settings,
            danmakuComposerBuilder: (context) => VideoDanmakuComposer(
              detail: detail,
              part: part,
              onLogin: () => showAppDialog<void>(
                context: context,
                builder: (_) => const AccountDialog(),
              ),
            ),
            window:
                WindowServiceScope.maybeOf(context) ??
                widget.dependencies.window,
            onToggleComments: () => ref
                .read(settingsControllerProvider.notifier)
                .setDanmakuEnabled(!settings.danmakuEnabled),
          );
        },
      ),
    );
    _router.routeInformationProvider.addListener(_routeChanged);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        unawaited(widget.dependencies.session.checkAppSession());
        _checkHomeBadge();
      },
      onExitRequested: () async {
        await widget.dependencies.close();
        return AppExitResponse.exit;
      },
    );
    unawaited(widget.dependencies.session.restore());
  }

  void _downloadVideo(
    BuildContext context,
    VideoDetail detail,
    VideoPart selected,
  ) {
    final settings =
        ref.read(settingsControllerProvider).value ??
        ref.read<AppSettings>(settingsDefaultsProvider);
    final items = DownloadItem.fromVideo(detail);
    final current = items
        .where((item) => item.part.cid == selected.cid)
        .firstOrNull;
    unawaited(
      showDownloadDialog(
        context,
        items: items,
        collection: detail.collection,
        initialKey: current?.key,
        initialSelection: DownloadSelection(
          quality: settings.preferredQuality,
          codec: settings.preferredVideoCodec,
          output: DownloadOutput.mp4,
        ),
      ),
    );
  }

  void _checkHomeBadge() {
    if (_router.routeInformationProvider.value.uri.path == '/' &&
        ref.exists(homeMessageCountProvider)) {
      ref.read(homeMessageCountProvider.notifier).check();
    }
  }

  void _routeChanged() {
    _checkHomeBadge();
    if (_router.routeInformationProvider.value.uri.path == '/history') {
      ref.invalidate(historyProvider);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _router.routeInformationProvider.removeListener(_routeChanged);
    _router.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final startup = ref.watch(quickSetupStartupProvider);
    final setup = ref.watch(pendingQuickSetupProvider) != null;
    // Keep consent and source changes observed while a card opens another tab.
    if (!setup && !startup.isLoading) {
      ref.listen(recommendationReporterProvider, (_, _) {});
    }
    ref.listen(authControllerProvider, (previous, next) {
      // Session epoch may change while the visible MID and name stay the same.
      ref.invalidate(watchLaterQueueRegistryProvider);
      if (previous?.isSignedIn != next.isSignedIn ||
          previous?.mid != next.mid ||
          previous?.userName != next.userName) {
        unawaited(
          widget.dependencies.images.changeScope(
            widget.dependencies.session.accountScope,
          ),
        );
        ref.invalidate(feedControllerProvider);
        ref.invalidate(watchLaterRemovalProvider);
        ref.invalidate(searchControllerProvider);
        ref.invalidate(videoDetailProvider);
        ref.invalidate(videoActionsControllerProvider);
        ref.invalidate(relatedVideosProvider);
        ref.invalidate(videoTagsProvider);
        ref.invalidate(videoCommentsProvider);
        ref.invalidate(historyProvider);
      }
    });
    final loaded = ref.watch(settingsControllerProvider);
    // Deferring the first frame alone still lets the router start authenticated
    // feed requests before saved guest preferences have been restored.
    final settingsPending =
        loaded.isLoading && !loaded.hasValue && !loaded.hasError;
    if (startup.isLoading || settingsPending) {
      return StartupWait(
        log: widget.dependencies.coreLog,
        settingsPending: settingsPending,
        setupPending: startup.isLoading,
      );
    }
    final settings =
        loaded.value ?? ref.watch<AppSettings>(settingsDefaultsProvider);
    final clipboardEnabled = ref.watch(clipboardLinksEnabledProvider);
    final androidLinks = setup ? null : ref.watch(androidPlaybackLinksProvider);
    final epoch = ref.watch(
      authControllerProvider.select(
        (_) => widget.dependencies.requests.sessionEpoch,
      ),
    );
    final cardInteractions = ref.watch(videoCardControllerProvider);
    final liveCardPreviews = ref.watch(liveCardPreviewControllerProvider);
    _input.configure(settings.shortcuts);
    widget.dependencies.playbackRateMemory.configure(
      enabled: settings.rememberPlaybackRate,
    );
    widget.dependencies.playbackVolumeMemory.configure(
      enabled: settings.rememberVolumeGlobally,
      defaultVolume: settings.defaultVolume,
    );
    final app = ImageCacheBinding(
      cache: widget.dependencies.images,
      child: MaterialApp.router(
        title: 'BiliSail',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const SmoothScrollBehavior(),
        builder: (context, child) => AndroidInterfaceHost(
          device: widget.dependencies.androidDevice,
          diagnostics: widget.dependencies.coreLog,
          onEconomyChanged: widget.dependencies.downloads.setEconomyMode,
          ready: loaded.hasValue && !setup,
          settings: settings,
          navigatorKey: _router.routerDelegate.navigatorKey,
          isRoot: () =>
              !_input.routes.modal &&
              !_input.routes.presenting &&
              _router.routeInformationProvider.value.uri.path == '/',
          save: (value) => ref
              .read(settingsControllerProvider.notifier)
              .setAndroidInterfaceMode(value),
          child: Builder(
            builder: (context) {
              final scope = TelevisionScope.maybeOf(context);
              final television = scope?.enabled ?? false;
              return WindowOrientationHost(
                window: widget.dependencies.window,
                orientation: settings.orientation,
                compactPortrait:
                    !television && scope?.televisionDisplay != true,
                child: VideoCompositionScope(
                  adapter: widget.videoComposition,
                  child: SmoothScrollScope(
                    animation: settings.wheelScrollAnimation,
                    dampingRatio: settings.wheelDampingRatio,
                    chromiumCurve: settings.chromiumScrollCurve,
                    distanceMultiplier: settings.wheelScrollDistanceMultiplier,
                    durationMultiplier: settings.wheelScrollDurationMultiplier,
                    child: AppInputHost<Object>(
                      dispatcher: _input,
                      routes: _input.routes,
                      onEditingChanged:
                          widget.dependencies.window.setTextInputActive,
                      child: WindowShortcutTarget(
                        window: widget.dependencies.window,
                        child: AppUpdateHost(
                          enabled: !setup,
                          fontMigration: widget.dependencies.settings,
                          activeDialog: () =>
                              _input.routes.modal ? _input.routes.top : null,
                          navigatorKey: _router.routerDelegate.navigatorKey,
                          child: AppNoticeHost(
                            child: VideoCardInteractionScope(
                              interactions: cardInteractions,
                              onNotice: showAppNotice,
                              hoverPlaybackEnabled:
                                  !television &&
                                  settings.videoCardHoverPlayback,
                              child: LiveCardPreviewScope(
                                controller: liveCardPreviews,
                                enabled:
                                    !television &&
                                    settings.videoCardHoverPlayback,
                                child: ResponsiveLayoutScope(
                                  settings: settings.responsiveLayout,
                                  child: ClipboardLinkHost(
                                    androidLinks: androidLinks,
                                    enabled:
                                        clipboardEnabled &&
                                        !setup &&
                                        !television &&
                                        scope?.televisionDisplay != true,
                                    desktop: widget
                                        .dependencies
                                        .window
                                        .hasDesktopWindow,
                                    router: _router,
                                    routes: _input.routes,
                                    sessionEpoch: epoch,
                                    child: AndroidSystemUi(
                                      child: child ?? const SizedBox.shrink(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: BiliTheme.light(
          font: settings.font,
          systemFontFamily: settings.systemFontFamily,
        ),
        darkTheme: BiliTheme.dark(
          neutral: settings.theme == AppThemePreference.darkNeutral,
          font: settings.font,
          systemFontFamily: settings.systemFontFamily,
        ),
        themeMode: switch (settings.theme) {
          AppThemePreference.system => ThemeMode.system,
          AppThemePreference.light => ThemeMode.light,
          AppThemePreference.dark ||
          AppThemePreference.darkNeutral => ThemeMode.dark,
        },
        routerConfig: _router,
      ),
    );
    return InterfaceScale(
      automaticFactor: widget.automaticInterfaceScale,
      child: FullTextTooltipScope(
        enabled: settings.fullTextTooltips,
        child: AppTransitionScope(
          enabled: settings.transitionAnimations,
          child: app,
        ),
      ),
    );
  }
}
