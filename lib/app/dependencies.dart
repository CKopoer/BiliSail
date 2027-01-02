import '../features/downloads/data/android_public_download_storage.dart';
import '../features/downloads/data/ios_download_photos_exporter.dart';
import '../features/downloads/data/ios_download_storage.dart';
import 'video_card_watch_later.dart';

import 'dart:async';

import '../core/platform/app_request_device.dart';
import '../core/platform/casting_support.dart';
import '../core/platform/live_network.dart';
import '../core/platform/mobile_playback_network.dart';
import '../core/platform/bilibili_login.dart';
import '../core/platform/bilibili_webview.dart';
import '../core/platform/playback_network.dart';
import '../features/playback/application/vod_route_health.dart';
import '../core/platform/playback_audio_focus.dart';

import 'dart:io';

import 'package:bili_api/bili_api.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../core/network/api_requests.dart';
import '../core/network/app_client_profile.dart';
import '../core/network/web_device_store.dart';
import '../domain/media_cdn.dart';
import '../domain/audio_quality.dart';
import '../core/logging/playback_diagnostic_log.dart';
import '../core/logging/core_diagnostic_log.dart';
import '../core/platform/log_archive_storage.dart';
import '../features/settings/application/log_export_controller.dart';
import '../features/settings/data/diagnostic_log_export_repository.dart';
import '../core/platform/window_service.dart';
import '../core/platform/app_icon_service.dart';
import '../core/platform/audio_service_media_controls.dart';
import '../core/platform/system_media_controls.dart';
import '../core/platform/system_media_volume.dart';
import '../core/platform/detached_playback_window.dart';
import '../core/platform/file_access_service.dart';
import '../core/platform/app_update_platform.dart';
import '../features/settings/application/update_download_controller.dart';
import '../features/settings/data/update_files.dart';
import '../features/comments/application/comment_image_saver.dart';
import '../features/comments/data/comment_image_file.dart';
import '../features/comments/data/comment_image_picker.dart';
import '../features/dynamic/application/dynamic_topic_controller.dart';
import '../features/dynamic/data/api_dynamic_topic_repository.dart';
import '../features/downloads/application/download_controller.dart';
import '../features/downloads/data/api_download_source_repository.dart';
import '../features/downloads/data/sqlite_download_repository.dart';
import '../features/downloads/data/download_file_store.dart';
import '../features/downloads/data/native_download_muxer.dart';
import '../features/downloads/data/http_download_transfer.dart';
import '../features/downloads/data/mobile_download_execution.dart';
import '../features/playback/data/offline_playback_repository.dart';
import '../features/video/application/featured_video_preparation.dart';
import '../core/platform/external_links.dart';
import '../core/platform/system_font_catalog.dart';
import '../core/storage/app_database.dart';
import '../core/storage/credential_store.dart';
import '../core/storage/image_byte_cache.dart';
import '../core/presentation/app_image_provider.dart';
import '../features/auth/application/auth_controller.dart';
import '../features/auth/application/account_overview_controller.dart';
import '../features/auth/data/api_account_overview_repository.dart';
import '../features/messages/application/messages_controller.dart';
import '../features/messages/application/message_center_controller.dart';
import '../features/messages/application/message_image_picker.dart';
import '../features/messages/domain/message_composer.dart';
import '../features/messages/data/api_message_center_repository.dart';
import '../features/messages/data/api_message_repository.dart';
import '../features/image_viewer/application/image_viewer_controller.dart';
import '../features/image_viewer/data/network_original_image_repository.dart';
import '../core/platform/image_export_service.dart';
import '../core/platform/player_battery.dart';
import '../features/playback/application/player_device_status.dart';
import '../features/playback/application/player_screenshot.dart';
import '../features/auth/data/session_repository.dart';
import '../features/profile/application/profile_controller.dart';
import '../features/profile/data/api_profile_repository.dart';
import '../features/feed/application/feed_controller.dart';
import '../features/feed/data/api_feed_repository.dart';
import '../features/feed/data/app_recommendation_identity_store.dart';
import '../features/feed/application/app_recommendation_identity.dart';
import '../features/feed/application/home_controller.dart';
import '../features/feed/application/watch_later_removal_controller.dart';
import '../features/feed/data/api_home_repository.dart';
import '../features/feed/application/favorite_folder_controller.dart';
import '../features/feed/data/api_favorite_folder_repository.dart';
import '../features/search/application/search_controller.dart';
import '../features/search/application/search_discovery_controller.dart';
import '../features/search/data/search_discovery_repository.dart';
import '../features/search/data/api_search_repository.dart';
import '../features/video/application/video_controller.dart';
import '../features/video/application/interactive_video_controller.dart';
import '../features/video/application/video_card_controller.dart';
import '../features/video/application/video_card_preview_playback.dart';
import '../features/video/application/video_actions_controller.dart';
import '../features/video/application/video_share_controller.dart';
import '../features/video/data/api_video_actions_repository.dart';
import '../features/video/application/video_author_controller.dart';
import '../features/video/data/api_video_author_repository.dart';
import '../features/video/application/collection_subscription_controller.dart';
import '../features/video/data/api_collection_subscription_repository.dart';
import '../features/video/application/video_comments_controller.dart';
import '../features/comments/data/api_comments_repository.dart';
import '../features/comments/application/comments_controller.dart';
import '../shared/application/bilibili_link_resolver.dart';
import '../shared/data/public_bilibili_link_repository.dart';
import '../features/article/application/article_provider.dart';
import '../features/article/data/api_article_repository.dart';
import '../features/dynamic/application/dynamic_actions_controller.dart';
import '../features/dynamic/data/api_dynamic_repository.dart';
import '../features/dynamic/application/dynamic_composer_controller.dart';
import '../features/dynamic/data/api_dynamic_composer_repository.dart';
import '../core/platform/local_image_picker.dart';
import '../features/playback/data/api_sponsor_repository.dart';
import '../features/video/data/api_video_repository.dart';
import '../features/video/application/video_extras_controller.dart';
import '../features/video/data/api_video_extras_repository.dart';
import '../features/library/application/library_controller.dart';
import '../features/library/data/sqlite_library_repository.dart';
import '../features/library/data/api_library_repository.dart';
import '../features/playback/application/playback_session.dart';
import '../features/playback/application/featured_prepared_engine.dart';
import '../features/playback/application/playback_manager.dart';
import '../features/playback/application/playback_rate_memory.dart';
import '../features/playback/application/playback_volume_memory.dart';
import '../features/playback/application/playback_listening_mode.dart';
import '../features/playback/data/api_playback_repository.dart';
import '../features/playback/data/api_video_preview_repository.dart';
import '../features/playback/data/api_playback_history_repository.dart';
import '../features/playback/data/api_content_playback_repository.dart';
import '../features/pgc/application/pgc_controller.dart';
import '../features/pgc/application/pgc_follow_controller.dart';
import '../features/pgc/data/api_pgc_follow_repository.dart';
import '../features/pgc/data/api_pgc_repository.dart';
import '../features/pgc/data/local_pgc_resume_repository.dart';
import '../features/pgc/application/pgc_danmaku_controller.dart';
import '../features/playback/application/danmaku_interaction_controller.dart';
import '../features/playback/data/api_danmaku_interaction_repository.dart';
import '../features/pgc/data/api_pgc_danmaku_repository.dart';
import '../features/live/application/live_danmaku_controller.dart';
import '../features/live/data/api_live_danmaku_repository.dart';
import '../features/live/application/live_controller.dart';
import '../features/live/data/api_live_repository.dart';
import '../features/live/application/live_card_preview_controller.dart';
import '../features/playback/data/local_progress_store.dart';
import '../features/settings/application/settings_controller.dart';
import '../features/settings/application/cdn_speed_test_controller.dart';
import '../features/settings/data/api_cdn_speed_test_repository.dart';
import '../features/settings/application/app_update_controller.dart';
import '../features/settings/data/github_update_repository.dart';
import '../features/settings/data/installed_app_version.dart';
import '../features/settings/data/sqlite_update_check_store.dart';
import '../features/settings/application/system_fonts_controller.dart';
import '../features/settings/data/sqlite_settings_repository.dart';
import '../features/settings/data/json_settings_files.dart';
import '../core/platform/android_device.dart';
import '../core/platform/android_playback_links.dart';
import 'platform_defaults.dart';
import '../features/playback/application/playback_viewers_controller.dart';
import '../features/playback/application/casting_controller.dart';
import '../features/playback/data/api_cast_media_repository.dart';
import '../features/playback/data/dlna_cast_repository.dart';

class AppDependencies {
  AppDependencies._(
    this.database,
    this.requests,
    this.api,
    this.session,
    this.library,
    this.playback,
    this._playbackRepository,
    this.playbackRateMemory,
    this.playbackVolumeMemory,
    this.window,
    this.sponsorTransport,
    this.playbackLog,
    this.coreLog,
    this.images,
    this.updates,
    this.cardPreviews,
    this.settings,
    this.downloads,
    this._androidDownloadStorage,
    this.downloadSources,
    this._downloadAccountSubscription,
    this._downloadDiagnosticSubscription,
    this._appRecommendationCredentials,
    this.androidDevice,
    this._mobileNetwork,
  );

  final AndroidDevice? androidDevice;
  final MobilePlaybackNetwork? _mobileNetwork;
  final AppDatabase database;
  final ApiRequests requests;
  final BiliApiClient api;
  ApiFeedRepository? _guestRecommendations;
  ApiFeedRepository get _guestFeed =>
      _guestRecommendations ??= ApiFeedRepository.guest(
        api,
        requests,
        appIdentity: appRecommendationIdentity,
      );
  final SessionRepository session;
  final CredentialStore _appRecommendationCredentials;
  late final appRecommendationIdentity = AppRecommendationIdentityStore(
    database: database,
    credentials: _appRecommendationCredentials,
    accountScope: () => session.accountScope,
    accountChanges: session.changes,
    sessionCredentials: session,
    onAuthorizationRejected: session.appAuthorizationRejected,
  );
  final SqliteLibraryRepository library;
  final ApiPlaybackRepository _playbackRepository;
  final PlaybackManager playback;
  final PlaybackRateMemory playbackRateMemory;
  final PlaybackVolumeMemory playbackVolumeMemory;
  final WindowService window;
  final playbackWindow = DesktopPlaybackWindowController();
  final DioApiTransport sponsorTransport;
  final PlaybackDiagnosticLog? playbackLog;
  final CoreDiagnosticLog? coreLog;
  final StreamSubscription<Object?> _downloadDiagnosticSubscription;
  final AppImageCache images;
  final GitHubUpdateRepository updates;
  final VideoCardPreviewPlayback cardPreviews;
  final SqliteSettingsRepository settings;
  final SqliteDownloadRepository downloads;
  final AndroidPublicDownloadStorage? _androidDownloadStorage;
  final ApiDownloadSourceRepository downloadSources;
  final StreamSubscription<Object?> _downloadAccountSubscription;
  final files = const FileAccessService();
  Future<void>? _closing;
  late final logExports = DiagnosticLogExportRepository(
    logDirectory: () async =>
        coreLog?.directory ??
        playbackLog?.directory ??
        Directory(
          path.join((await getApplicationSupportDirectory()).path, 'logs'),
        ),
    flush: () async {
      await coreLog?.flush();
      await playbackLog?.flush();
    },
    metadata: () async {
      String? version;
      try {
        version = (await loadInstalledAppVersion().timeout(
          const Duration(seconds: 3),
        )).label;
      } on Exception {
        /* Still export available logs. */
      }
      return {
        'appVersion': version,
        'platform': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'dartVersion': Platform.version,
        'coreLoggingAvailable': coreLog != null,
        'playbackLoggingAvailable': playbackLog != null,
        ...await const LogArchiveStorage().deviceInfo(),
      };
    },
    save: (bytes, name) async {
      try {
        final location = await const LogArchiveStorage().save(bytes, name);
        coreLog?.record(CoreDiagnosticEvent.logExported);
        return location;
      } catch (error, stack) {
        coreLog?.record(
          CoreDiagnosticEvent.logExportFailed,
          error: error,
          stack: stack,
        );
        rethrow;
      }
    },
  );

  static Future<AppDependencies> create({
    CredentialStore? credentials,
    CredentialStore? appRecommendationCredentials,
    AppDatabase? databaseOverride,
    WindowService? windowOverride,
    CoreDiagnosticLog? coreLog,
  }) async {
    coreLog?.startupStage(StartupStage.dependenciesStarted);
    initializePlayerBackend();
    final window = windowOverride ?? WindowService();
    await window.initialize();
    final database = databaseOverride ?? await AppDatabase.open();
    await database.readSetting('schema_probe');
    coreLog ??= await CoreDiagnosticLog.create();
    coreLog?.startupStage(StartupStage.databaseReady);
    final requests = ApiRequests(diagnostics: coreLog);
    final images = AppImageCache(
      ImageByteCache(
        enabled: false,
        directory: () async {
          final root = await getApplicationCacheDirectory();
          return Directory(path.join(root.path, 'public_images_v1'));
        },
      ),
    );
    final webDevice = WebDeviceStore(
      SystemCredentialStore(keyPrefix: 'bilisail.web_device.v1'),
    );
    late final SessionRepository session;
    final api = BiliApiClient(
      onGrpcAuthenticationFailure: (token) =>
          session.appAuthorizationRejected(token),
      grpcIdentity: () {
        final app = session.appCredentials;
        if (app == null ||
            app.invalid ||
            session.accountScope != 'user:${app.mid}') {
          return null;
        }
        return ApiGrpcIdentity(
          profile: app.clientKind.apiProfile,
          mid: app.mid,
          accessToken: app.accessToken,
          buvid: app.buvid,
          expiresAt: app.expiresAt,
        );
      },
      loadAppDevice: const AppRequestDevice().load,
      sessionProvider: requests,
      prepareWebRequests: true,
      loadWebDevice: webDevice.load,
      saveWebDevice: webDevice.save,
    );
    late final AppDependencies dependencies;
    final library = SqliteLibraryRepository(
      database,
      accountScope: () => session.accountScope,
    );
    final sponsorTransport = DioApiTransport();
    final playbackLog = await PlaybackDiagnosticLog.create();
    final device = Platform.isAndroid ? AndroidDevice() : null;
    await device?.initialize();
    if (device != null) coreLog?.startupStage(StartupStage.deviceChecked);
    final profile = device?.value;
    final television =
        profile != null && (profile.leanback || profile.television);
    final settings = SqliteSettingsRepository(
      database,
      defaultOrientation: orientationForPlatform(
        defaultTargetPlatform,
        television: television,
      ),
      defaultRecommendationSource: defaultRecommendationSource,
      defaultShortcuts: defaultShortcuts,
      defaultMobileMiniPlayerMode: mobileMiniPlayerModeForPlatform(
        defaultTargetPlatform,
      ),
      defaultQuickFavorite: quickFavoriteForPlatform(
        defaultTargetPlatform,
        television: television,
      ),
      defaultHighEnergyProgressEnabled: defaultHighEnergyProgressEnabled,
      defaultDanmakuArea: defaultDanmakuArea,
      defaultDanmakuFontScale: defaultDanmakuFontScale,
      androidDanmakuDefaults: device == null
          ? null
          : (
              detectedTelevision: television,
              televisionScale: danmakuFontScaleForPlatform(
                defaultTargetPlatform,
                television: true,
              ),
            ),
      defaultPlayerControlsMode: defaultPlayerControlsMode,
      defaultPlayerDoubleTapAction: defaultPlayerDoubleTapAction,
      defaultVideoCardHoverPlayback: defaultVideoCardHoverPlayback,
      defaultFullTextTooltips: defaultFullTextTooltips,
      defaultHomeCardCoverRatio: defaultHomeCardCoverRatio,
    );
    final mobileNetwork = (Platform.isAndroid && !television) || Platform.isIOS
        ? MobilePlaybackNetwork()
        : null;
    Future<MediaCdnPolicy> cdnPreference() async =>
        (await settings.load()).mediaCdnFor(mobileNetwork?.value);
    Future<AudioQualityPreference> audioQualityPreference() async =>
        (await settings.load()).preferredAudioQuality;
    final playbackRepository = ApiPlaybackRepository(
      api,
      requests,
      cdnPreference: cdnPreference,
      audioQualityPreference: audioQualityPreference,
      imageDimensions: images.dimensions,
    );
    final downloadSources = ApiDownloadSourceRepository(
      api,
      requests,
      accountScope: () => session.accountScope,
      cdnPreference: cdnPreference,
    );
    final androidDownloadStorage = Platform.isAndroid
        ? const AndroidPublicDownloadStorage()
        : null;
    final iosDownloadPhotos = Platform.isIOS
        ? IosDownloadPhotosExporter(coreLog)
        : null;
    final directoryAccess = Platform.isMacOS
        ? MacOSDownloadDirectoryAccess()
        : null;
    late final SqliteDownloadRepository downloads;
    downloads = SqliteDownloadRepository(
      database,
      downloadSources,
      muxer: NativeDownloadMuxer(),
      setBackgroundActive: Platform.isAndroid || Platform.isIOS
          ? (active) =>
                MobileDownloadExecution.setActive(active, downloads.pauseAll)
          : null,
      transfer: Platform.isIOS
          ? const HttpDownloadTransfer(background: IosBackgroundTransfer())
          : null,
      publicStorage: Platform.isIOS
          ? const IosDownloadStorage()
          : androidDownloadStorage,
      requestMergedDownloadAccess: iosDownloadPhotos?.requestAccess,
      onMergedDownloadCompleted: iosDownloadPhotos?.save,
      defaultDirectory: const FileAccessService().defaultDownloadDirectory,
      files: DownloadFileStore(
        restoreDirectoryAccess: directoryAccess?.restore,
        rememberDirectoryAccess: directoryAccess?.remember,
        trustedDocumentsDirectory:
            const FileAccessService().trustedDownloadDocumentsDirectory,
      ),
    );
    MediaKitEngine createPlayerEngine() =>
        MediaKitEngine(onDiagnostic: playbackLog?.record);
    final featuredStandby = FeaturedPreparedEngine(
      createEngine: createPlayerEngine,
    );
    final cardPreviews = VideoCardPreviewPlayback(
      createEngine: createPlayerEngine,
    );
    String? lastDownloadSummary;
    final downloadDiagnosticSubscription = downloads.changes.listen((state) {
      final active = state.tasks.where((task) => task.active).length;
      final failed = state.tasks.where((task) => task.failure != null).length;
      final queued = state.tasks.length;
      final summary = '$active:$failed:$queued:${state.failure?.kind.name}';
      if (summary == lastDownloadSummary) return;
      lastDownloadSummary = summary;
      coreLog?.record(
        CoreDiagnosticEvent.downloadState,
        active: active,
        failed: failed,
        queued: queued,
        error: state.failure,
      );
    });
    final playbackRateMemory = PlaybackRateMemory();
    final vodRouteHealth = VodRouteHealth(
      readNetwork: playbackNetworkFingerprint,
    );
    final playbackListeningMode = PlaybackListeningMode();
    final playbackVolumeMemory = PlaybackVolumeMemory(
      savedVolume: await settings.loadRememberedVolume(),
      saveVolume: settings.saveRememberedVolume,
      onSaveError: (error, stack) => FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'playback volume persistence',
        ),
      ),
    );
    SystemMediaControls? systemMedia;
    coreLog?.startupStage(StartupStage.mediaControlsStarted);
    try {
      systemMedia = await createSystemMediaControls();
    } catch (_) {
      reportSystemMediaFailure();
    }
    final audioFocus = await PlaybackAudioFocus.mobile();
    coreLog?.startupStage(StartupStage.mediaControlsFinished);
    final playback = PlaybackManager(
      systemMediaControls: systemMedia,
      createSession: (sleepTimer) {
        final networkContent = ApiContentPlaybackRepository(
          PgcClient(api),
          LiveClient(api),
          requests,
          cdnPreference: cdnPreference,
          audioQualityPreference: audioQualityPreference,
        );
        final repository = OfflinePlaybackRepository(
          downloads: downloads,
          network: playbackRepository,
          networkMetadata: playbackRepository,
          networkContent: networkContent,
        );
        final engine = createPlayerEngine();
        late final PlaybackSession playbackSession;
        return playbackSession = PlaybackSession(
          audioFocus: audioFocus,
          readSystemVolume: SystemMediaVolume.isSupported
              ? const SystemMediaVolume().read
              : null,
          cardPreviews: Platform.isWindows ? cardPreviews : null,
          sleepTimer: sleepTimer,
          rateMemory: playbackRateMemory,
          vodRouteHealth: vodRouteHealth,
          onRouteOpened: (generation, route) {
            if (playbackSession.engine case final MediaKitEngine active) {
              playbackLog?.recordRoute(active.diagnosticId, generation, route);
            }
          },
          volumeMemory: playbackVolumeMemory,
          listeningMode: playbackListeningMode,
          sponsorRepository: ApiSponsorRepository(
            SponsorBlockClient(sponsorTransport),
          ),
          engine: engine,
          featuredStandby: featuredStandby,
          resolveFeatured: playbackRepository.resolveForFeaturedPreparation,
          repository: repository,
          historyRepository: ApiPlaybackHistoryRepository(
            PlaybackHistoryClient(api),
            requests,
            loadAppIdentity: () =>
                dependencies.appRecommendationIdentity.requestIdentity(),
            accountScope: () => session.accountScope,
          ),
          sessionEpoch: () => requests.sessionEpoch,
          metadataRepository: repository,
          contentRepository: repository.content,
          isRoomLive: networkContent.isRoomLive,
          onLiveRecovery: (generation, outcome) {
            if (playbackSession.engine case final MediaKitEngine active) {
              playbackLog?.recordLiveRecovery(
                active.diagnosticId,
                generation,
                outcome,
              );
            }
          },
          defaultLiveQuality: defaultNetworkLiveQuality,
          playbackNetwork: mobileNetwork,
          accountScope: () => session.accountScope,
          progress: LocalProgressStore(
            readProgress: library.resumePosition,
            writeProgress:
                (scope, video, part, position, duration, {episodeId}) =>
                    library.saveProgress(
                      scope: scope,
                      video: video,
                      part: part,
                      position: position,
                      duration: duration,
                      episodeId: episodeId,
                    ),
          ),
        );
      },
    );
    session = SessionRepository(
      loginClientFactory: () => BiliApiClient(
        loadAppDevice: const AppRequestDevice().load,
        prepareWebRequests: true,
        loadWebDevice: webDevice.load,
        saveWebDevice: webDevice.save,
      ),
      loadAppDevice: () => dependencies.appRecommendationIdentity.deviceId(),
      api: api,
      requests: requests,
      credentials: credentials ?? SystemCredentialStore(),
      onSessionChanged: (scope) async {
        try {
          await downloads.sessionChanged();
        } finally {
          await images.clearSession(scope);
          try {
            await cardPreviews.stop();
            await playback.stop();
          } finally {
            if (scope != 'guest') await database.clearPrivateHistory(scope);
          }
        }
      },
    );
    coreLog?.startupStage(StartupStage.downloadsStarted);
    await downloads.initialize();
    var downloadAccount = (session.accountScope, requests.sessionEpoch);
    final downloadAccountSubscription = session.changes.listen((_) {
      final next = (session.accountScope, requests.sessionEpoch);
      if (next != downloadAccount) {
        downloadAccount = next;
        // The repository publishes storage errors in the queue state.
        unawaited(downloads.sessionChanged().catchError((Object _) {}));
      }
    });
    dependencies = AppDependencies._(
      database,
      requests,
      api,
      session,
      library,
      playback,
      playbackRepository,
      playbackRateMemory,
      playbackVolumeMemory,
      window,
      sponsorTransport,
      playbackLog,
      coreLog,
      images,
      GitHubUpdateRepository(
        versionLoader: loadInstalledAppVersion,
        targetLoader: const AppUpdatePlatform().target,
      ),
      cardPreviews,
      settings,
      downloads,
      androidDownloadStorage,
      downloadSources,
      downloadAccountSubscription,
      downloadDiagnosticSubscription,
      appRecommendationCredentials ??
          SystemCredentialStore(keyPrefix: 'bilisail.app_recommendation.v1'),
      device,
      mobileNetwork,
    );
    if (coreLog != null) {
      androidDownloadStorage?.startMediaScanLogging(coreLog);
    }
    return dependencies;
  }

  Widget scope(Widget child) {
    final videos = ApiVideoRepository(api, requests);
    final videoActions = ApiVideoActionsRepository(
      VideoActionsClient(api),
      requests,
      accountScope: () => session.accountScope,
      appCredentials: () => session.appCredentials,
    );
    final feed = ApiFeedRepository(
      api,
      requests,
      appIdentity: appRecommendationIdentity,
    );
    final live = ApiLiveRepository(
      LiveClient(api),
      requests,
      accountScope: () => session.accountScope,
    );
    return ProviderScope(
      overrides: [
        logExportRepositoryProvider.overrideWithValue(logExports),
        bilibiliLinkRepositoryProvider.overrideWithValue(
          PublicBilibiliLinkRepository(api, requests),
        ),
        downloadRepositoryProvider.overrideWithValue(downloads),
        autoImportDownloadsToPhotosProvider.overrideWithValue(
          downloads.onMergedDownloadCompleted != null,
        ),
        if (files.downloadDirectoryPicker case final pick?)
          downloadDirectoryPickerProvider.overrideWithValue(
            DownloadDirectoryChooser(
              pick: pick,
              pickerOnly: files.requiresDownloadDirectoryPicker,
              discard: Platform.isMacOS || Platform.isIOS
                  ? files.discardDownloadDirectory
                  : null,
            ),
          ),
        publicDownloadStorageProvider.overrideWithValue(
          _androidDownloadStorage,
        ),
        downloadSourceRepositoryProvider.overrideWithValue(downloadSources),
        sessionEpochProvider.overrideWithValue(() => requests.sessionEpoch),
        castMediaRepositoryProvider.overrideWithValue(
          ApiCastMediaRepository(
            api,
            requests,
            credentials: () => session.appCredentials,
          ),
        ),
        castDeviceRepositoryFactoryProvider.overrideWithValue(
          () => DlnaCastRepository(
            enableMulticastReception: Platform.isAndroid
                ? enableAndroidCastMulticast
                : null,
          ),
        ),
        castLifetimeTrackerProvider.overrideWithValue(requests.trackLifetime),
        playbackViewerRepositoryProvider.overrideWithValue(_playbackRepository),
        appUpdateRepositoryProvider.overrideWithValue(updates),
        if (const AppUpdatePlatform().supported)
          updateFilesProvider.overrideWithValue(
            GitHubUpdateFiles(
              cache: getApplicationCacheDirectory,
              handoff: const AppUpdatePlatform().handoff,
            ),
          ),
        updateCheckStoreProvider.overrideWithValue(
          SqliteUpdateCheckStore(database),
        ),
        appUpdateLinkOpenerProvider.overrideWith(
          (ref) => ref.watch(externalLinkOpenerProvider),
        ),
        accountMessageIndicatorProvider.overrideWith((ref) {
          final count = ref.watch(homeMessageCountProvider);
          return AccountMessageIndicator(
            count: count.isLoading || count.hasError ? 0 : count.value ?? 0,
            failed: count.hasError,
            refresh: () =>
                ref.read(homeMessageCountProvider.notifier).check(retry: true),
          );
        }),
        accountOverviewRepositoryProvider.overrideWithValue(
          ApiAccountOverviewRepository(AccountClient(api), requests),
        ),
        lotteryPageOpenerProvider.overrideWithValue(
          (context, uri, {onRepost}) => showLotteryPage(
            context,
            uri,
            requests: requests,
            jar: api.cookieJar,
            onRepost: onRepost,
          ),
        ),
        messagePageOpenerProvider.overrideWithValue(
          (context, uri) => showMessagePage(
            context,
            uri,
            requests: requests,
            jar: api.cookieJar,
          ),
        ),
        messageRepositoryProvider.overrideWithValue(
          ApiMessageRepository(
            MessageClient(
              api,
              onSessionPage: requests.diagnostics?.messageSessionPage,
            ),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        messageCenterRepositoryProvider.overrideWithValue(
          ApiMessageCenterRepository(
            MessageCenterClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        messageImagePickerProvider.overrideWithValue(({int? viewId}) async {
          final images = await pickCommentImages(1, viewId: viewId);
          if (images.isEmpty) return null;
          final image = images.first;
          return MessageLocalImage(
            bytes: image.bytes,
            mimeType: image.mimeType,
          );
        }),
        pgcRepositoryProvider.overrideWithValue(
          ApiPgcRepository(
            PgcClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        courseRepositoryProvider.overrideWithValue(
          ApiPgcRepository(
            PgcClient(api),
            requests,
            course: true,
            accountScope: () => session.accountScope,
          ),
        ),
        pgcFollowRepositoryProvider.overrideWithValue(
          ApiPgcFollowRepository(
            PgcClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        pgcResumeRepositoryProvider.overrideWithValue(
          LocalPgcResumeRepository(
            resumeEnabled: () async => (await settings.load()).resumePlayback,
            latestEpisode: library.latestPgcEpisode,
            latestCourseEpisode: (scope, ids) =>
                library.latestPgcEpisode(scope, ids, course: true),
          ),
        ),
        danmakuInteractionRepositoryProvider.overrideWithValue(
          ApiDanmakuInteractionRepository(
            VideoActionsClient(api),
            requests,
            () => session.current.isSignedIn,
          ),
        ),
        pgcDanmakuRepositoryProvider.overrideWithValue(
          ApiPgcDanmakuRepository(
            VideoActionsClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        liveRepositoryProvider.overrideWithValue(live),
        livePreviewRepositoryProvider.overrideWithValue(live),
        liveViewerRepositoryProvider.overrideWithValue(live),
        liveChatRepositoryProvider.overrideWithValue(live),
        liveDanmakuRepositoryProvider.overrideWithValue(
          ApiLiveDanmakuRepository(
            LiveClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        feedRepositoryProvider.overrideWithValue(feed),
        guestFeedRepositoryProvider.overrideWith((ref) => _guestFeed),
        videoFeedbackRepositoryProvider.overrideWithValue(feed),
        appRecommendationIdentityRepositoryProvider.overrideWithValue(
          appRecommendationIdentity,
        ),
        homeRepositoryProvider.overrideWithValue(
          ApiHomeRepository(
            HomeClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        guestLiveRecommendationsProvider.overrideWith(
          (ref) => ApiHomeRepository(
            HomeClient(_guestFeed.api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        favoriteFolderRepositoryProvider.overrideWithValue(
          ApiFavoriteFolderRepository(
            FavoriteFolderClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        searchRepositoryProvider.overrideWithValue(
          ApiSearchRepository(api, requests),
        ),
        searchHistoryScopeProvider.overrideWith((ref) {
          ref.watch(authControllerProvider.select((state) => state.mid));
          return session.accountScope;
        }),
        searchHistoryRecordingProvider.overrideWith(
          (ref) => ref.watch(
            settingsControllerProvider.select(
              (state) => state.asData?.value.recordSearchHistory ?? false,
            ),
          ),
        ),
        searchHistoryRecordingWriterProvider.overrideWith(
          (ref) =>
              (enabled) => ref
                  .read(settingsControllerProvider.notifier)
                  .setRecordSearchHistory(enabled),
        ),
        searchDiscoveryRepositoryProvider.overrideWithValue(
          SqliteSearchDiscoveryRepository(
            database,
            SearchClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        profileRepositoryProvider.overrideWithValue(
          ApiProfileRepository(
            ProfileClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        videoActionsRepositoryProvider.overrideWithValue(videoActions),
        videoShareRepositoryProvider.overrideWithValue(videoActions),
        featuredPlayInfoPreparationProvider.overrideWithValue(
          _playbackRepository.featuredPlayInfo.prepare,
        ),
        videoRepositoryProvider.overrideWithValue(videos),
        interactiveVideoRepositoryProvider.overrideWithValue(videos),
        videoCardPreviewPlaybackProvider.overrideWithValue(cardPreviews),
        videoCardWatchLaterRepositoryProvider.overrideWith(
          (ref) => AppVideoCardWatchLaterRepository(
            ref.watch(homeRepositoryProvider),
            (entry, cancellation) => ref
                .read(watchLaterRemovalProvider(session.accountScope).notifier)
                .remove(entry, cancellation: cancellation),
            removedIds: () => ref
                .read(watchLaterRemovalProvider(session.accountScope))
                .removed,
          ),
        ),
        videoCardWatchLaterAddedProvider.overrideWith(
          (ref) =>
              (id) => ref
                  .read(
                    watchLaterRemovalProvider(session.accountScope).notifier,
                  )
                  .restore(id.value),
        ),
        videoCardPlaybackRepositoryProvider.overrideWithValue(
          ApiVideoPreviewRepository(
            api,
            requests,
            cdnPreference: () async => (await settings.load()).mediaCdn,
          ),
        ),
        collectionSubscriptionRepositoryProvider.overrideWithValue(
          ApiCollectionSubscriptionRepository(
            CollectionSubscriptionClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        videoAuthorRepositoryProvider.overrideWithValue(
          ApiVideoAuthorRepository(
            VideoAuthorClient(api),
            FollowGroupClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        videoExtrasRepositoryProvider.overrideWithValue(
          ApiVideoExtrasRepository(api, requests),
        ),
        commentImagePickerProvider.overrideWithValue(pickCommentImages),
        videoCommentsRepositoryProvider.overrideWithValue(
          ApiCommentsRepository(
            api,
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        commentsRepositoryProvider.overrideWith(
          (ref, type) => ApiCommentsRepository(
            api,
            requests,
            type: type,
            accountScope: () => session.accountScope,
          ),
        ),
        articleRepositoryProvider.overrideWithValue(
          ApiArticleRepository(ArticleClient(api), requests),
        ),
        dynamicRepositoryProvider.overrideWithValue(
          ApiDynamicRepository(
            DynamicClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        dynamicImagePickerProvider.overrideWithValue(
          (remaining, {int? viewId}) => pickLocalImages(
            remaining,
            viewId: viewId,
            label: '动态图片',
            maxCount: DynamicComposerState.maxImages,
          ),
        ),
        dynamicComposerRepositoryProvider.overrideWithValue(
          ApiDynamicComposerRepository(
            DynamicPublishClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        dynamicTopicRepositoryProvider.overrideWithValue(
          ApiDynamicTopicRepository(
            DynamicTopicClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        libraryRepositoryProvider.overrideWithValue(
          ApiLibraryRepository(
            WatchHistoryClient(api),
            requests,
            accountScope: () => session.accountScope,
          ),
        ),
        settingsRepositoryProvider.overrideWithValue(settings),
        settingsFileRepositoryProvider.overrideWithValue(
          JsonSettingsFiles(settings),
        ),
        quickSetupRepositoryProvider.overrideWith(
          (_) => playback.sessions.isEmpty ? settings : null,
        ),
        appIconServiceProvider.overrideWithValue(const NativeAppIconService()),
        cdnSpeedTestRepositoryProvider.overrideWithValue(
          ApiCdnSpeedTestRepository(api, requests),
        ),
        settingsDefaultsProvider.overrideWithValue(settings.defaults),
        networkQualitySupportedProvider.overrideWithValue(
          _mobileNetwork != null,
        ),
        systemFontCatalogProvider.overrideWithValue(
          const NativeSystemFontCatalog(),
        ),
        authRepositoryProvider.overrideWithValue(session),
        originalImageRepositoryProvider.overrideWith((ref) {
          ref.watch(imageViewerSessionProvider);
          final transport = PublicImageTransport();
          ref.onDispose(transport.close);
          return NetworkOriginalImageRepository(loader: transport.load);
        }),
        if (Platform.isIOS || Platform.isLinux)
          commentImageSaverProvider.overrideWithValue(saveCommentImageFile),
        if (Platform.isAndroid)
          androidPlaybackLinksProvider.overrideWithValue(
            const AndroidPlaybackLinks(),
          ),
        if (Platform.isAndroid || Platform.isIOS) ...[
          bilibiliLoginOpenerProvider.overrideWithValue(openBilibiliLogin),
          playerBatteryReaderProvider.overrideWithValue(readPlayerBattery),
          playerScreenshotProvider.overrideWith(
            (ref) => PlayerScreenshot(
              const NativeImageExportService().savePlayerFrame,
            ),
          ),
        ],
        imageExportServiceProvider.overrideWithValue(
          const NativeImageExportService(),
        ),
        imageViewerSessionProvider.overrideWith(
          (ref) => ref.watch(
            authControllerProvider.select(
              (state) => (state.status, state.mid, requests.sessionEpoch),
            ),
          ),
        ),
        playbackManagerProvider.overrideWithValue(playback),
      ],
      child: child,
    );
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    coreLog?.record(CoreDiagnosticEvent.shutdown);
    androidDevice?.dispose();
    updates.close();
    try {
      await _downloadAccountSubscription.cancel();
      await _downloadDiagnosticSubscription.cancel();
      await downloads.close();
      await cardPreviews.close();
    } finally {
      try {
        // Keep the account epoch valid until the last playback progress flush.
        await playbackWindow.close(
          mainWindow: window,
          releasePlayback: playback.close,
        );
      } finally {
        _mobileNetwork?.dispose();
        _androidDownloadStorage?.stopMediaScanLogging();
        requests.advanceSession();
        try {
          try {
            await appRecommendationIdentity.close();
          } finally {
            await session.dispose();
          }
        } finally {
          try {
            sponsorTransport.close();
            _guestRecommendations?.api.close();
            api.close();
          } finally {
            try {
              try {
                await playbackVolumeMemory.flush();
              } finally {
                await database.close();
              }
            } finally {
              try {
                await playbackLog?.close();
                await coreLog?.close();
                await images.close();
              } finally {
                await window.dispose();
              }
            }
          }
        }
      }
    }
  }
}
