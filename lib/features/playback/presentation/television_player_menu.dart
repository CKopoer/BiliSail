part of 'playback_panel.dart';

typedef _TelevisionChoice = (String, VoidCallback);

extension _TelevisionPlayerMenu on _TelevisionPlayerState {
  void _exit() {
    _closeControls();
    if (view.fullScreen) {
      view.onFullScreen();
    } else if (view.navigation.value case final navigation?) {
      view.onNavigate(navigation.onBack);
    } else {
      unawaited(Navigator.maybePop(context));
    }
  }

  Widget _action(
    String label,
    VoidCallback activate, {
    FocusNode? focus,
    IconData? icon,
  }) {
    final style =
        TextButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? const Color(0xff96375e)
                : Colors.black38,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.focused)
                ? const BorderSide(width: 3, color: Colors.white)
                : BorderSide.none,
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextButton.icon(
        focusNode: focus,
        style: style,
        onPressed: activate,
        icon: icon == null ? null : Icon(icon),
        label: Text(label),
      ),
    );
  }

  Widget _row(List<Widget> actions, {bool top = false}) => Focus(
    canRequestFocus: false,
    onKeyEvent: (_, event) {
      final key = event.logicalKey;
      if (key != LogicalKeyboardKey.arrowUp &&
          key != LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent && !event.synthesized) {
        if ((key == LogicalKeyboardKey.arrowUp) == top) {
          _closeControls();
        } else if (_seekable) {
          _timeline.requestFocus();
        } else {
          (top ? _play : _back).requestFocus();
        }
      }
      return KeyEventResult.handled;
    },
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(mainAxisSize: MainAxisSize.min, children: actions),
    ),
  );

  Widget _top(EdgeInsets inset) {
    final details = _actions?.openDetails ?? _scope?.toggleDetails;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(inset.left, inset.top + 4, inset.right, 10),
      color: Colors.black87,
      child: Row(
        children: [
          Expanded(
            child: Text(
              session.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 22, color: Colors.white),
            ),
          ),
          Flexible(
            flex: 2,
            child: _row([
              _action('返回', _exit, focus: _back, icon: Icons.arrow_back),
              if (details != null) _action('查看详情', details),
              if (_scope case final scope?) _action('工作区', scope.openPanel),
              _action('更多', _more, icon: Icons.more_horiz),
            ], top: true),
          ),
        ],
      ),
    );
  }

  Widget _bottom(EdgeInsets inset, PlaybackPageCommands? actions) {
    final media = session.media;
    final next = _actions?.nextFeatured ?? actions?.nextPart;
    final previous = _actions?.previousFeatured ?? actions?.previousPart;
    final play = session.error != null
        ? '重试'
        : snapshot.desiredPlaying
        ? '暂停'
        : '播放';
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        inset.left,
        6,
        inset.right,
        inset.bottom + 6,
      ),
      color: Colors.black87,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_seekable) _progress(),
          _row([
            if (!session.isLive &&
                previous != null &&
                (_featured || actions?.hasPrevious == true))
              _action(_featured ? '上一条' : '上一集', previous),
            _action(
              play,
              () {
                _toggle();
                if (_featured) _closeControls();
              },
              focus: _play,
              icon: session.error != null
                  ? Icons.refresh
                  : snapshot.desiredPlaying
                  ? Icons.pause
                  : Icons.play_arrow,
            ),
            if (_temporaryRate != null)
              _action('恢复倍速', () => _update(_stopTemporary)),
            if (_featured && _actions?.openDetails != null)
              _action('详情', _actions!.openDetails!),
            if (_actions?.openAuthor case final author?) _action('作者', author),
            if (_actions?.openComments case final comments?)
              _action('评论', comments),
            if (!session.isLive &&
                next != null &&
                (_featured || actions?.hasNext == true))
              _action(_featured ? '下一条' : '下一集', next),
            if (actions?.episodePicker != null)
              _action('选集', () => unawaited(owner._openEpisodePicker())),
            if (session.isLive && media != null) _action('直播流与线路', _openLines),
            if (_actions?.openChat case final chat?) _action('聊天', chat),
            if (media != null && media.qualities.length > 1)
              _action(
                '画质',
                () => _choose('画质', [
                  for (final quality in media.qualities)
                    (
                      media.qualityLabels[quality] ??
                          playbackQualityLabel(quality),
                      () => unawaited(session.changeQuality(quality)),
                    ),
                ], selected: media.qualities.toList().indexOf(media.quality)),
              ),
            if (!session.isLive) _action('倍速', _rates),
            _action('弹幕', _danmaku),
            if (!session.isLive) _action('字幕', _subtitles),
            _action('更多', _more),
          ]),
        ],
      ),
    );
  }

  Widget _progress() => Focus(
    focusNode: _timeline,
    onKeyEvent: _timelineKey,
    child: ListenableBuilder(
      listenable: _timeline,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(
            width: 3,
            color: _timeline.hasPrimaryFocus
                ? _editing
                      ? Colors.amber
                      : Colors.white
                : Colors.transparent,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: PlaybackSnapshotBuilder(
            snapshots: session.snapshots,
            select: (s) => (s.position, s.duration, s.buffered),
            builder: (context, state) {
              final target = _preview ?? state._displayedProgressPosition;
              final storyboard = session.storyboard;
              final frame = storyboard?.frameAt(target);
              final step = [1, settings.shortcuts.seekSeconds, 60][_step];
              return Row(
                children: [
                  Text(
                    formatPlaybackTime(target),
                    style: TextStyle(
                      color: _preview != null ? Colors.amber : Colors.white,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_editing)
                          Text(
                            '左右定位 · 上下调整步长 $step 秒 · 确认提交 · 返回取消',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ExcludeFocus(
                          child: IgnorePointer(
                            child: PlaybackTimelineBar(
                              playerBoundsKey: owner._playerBoundsKey,
                              position: target,
                              duration: state.duration,
                              buffered: state.buffered,
                              chapters: session.chapters,
                              highEnergy: session.highEnergy,
                              storyboard: session.storyboard,
                              sourceGeneration: session.sourceGeneration,
                              onPreviewRequest: () =>
                                  unawaited(session.ensureStoryboard()),
                              onSeek: session.seek,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_preview != null && storyboard != null && frame != null)
                    StoryboardThumbnail(
                      storyboard: storyboard,
                      frame: frame,
                      width: 96,
                      height: 54,
                    ),
                  Text(formatPlaybackTime(state.duration)),
                ],
              );
            },
          ),
        ),
      ),
    ),
  );

  void _rates() => _choose('播放速度', [
    for (final rate in session.playbackRates)
      ('${rate}x', () => unawaited(session.setRate(rate))),
  ], selected: session.playbackRates.toList().indexOf(session.commandRate));

  void _danmaku() => _choose('弹幕', [
    (settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕', view.onToggleComments),
    if (view.danmakuComposerBuilder != null)
      ('发送弹幕', () => unawaited(owner._openComposerDialog(context))),
    ('弹幕设置', () => unawaited(owner._openSettings(1))),
  ]);

  void _subtitles() => _choose('字幕', [
    ('关闭字幕', () => unawaited(session.selectSubtitle(-1))),
    for (var i = 0; i < session.subtitleTracks.length; i++)
      (
        playbackSubtitleLabel(session.subtitleTracks[i]),
        () => unawaited(session.selectSubtitle(i)),
      ),
    ('字幕样式', () => unawaited(owner._openSettings(2))),
  ], selected: session.selectedSubtitle + 1);

  void _openLines() {
    final media = session.media;
    if (media == null || !session.isLive) return;
    unawaited(
      showLiveStreamPicker(
        context,
        session: session,
        media: media,
        onMenuChanged: owner._onControlsMenuChanged,
      ),
    );
  }

  void _stopTemporary() {
    final generation = _temporaryRate;
    if (generation == null) return;
    _temporaryRate = null;
    unawaited(session.endTemporaryRate(expectedGeneration: generation));
  }

  void _startTemporary() {
    if (!_current || session.isLive) return;
    _update(() => _temporaryRate = snapshot.generation);
    unawaited(session.beginTemporaryRate(settings.shortcuts.holdRate));
  }

  void _more() {
    final media = session.media;
    final mini = MiniPlayerActions.maybeOf(context);
    _choose('更多播放选项', [
      if (_scope case final scope?) ...[
        ('工作区', scope.openPanel),
        ('查看详情', _actions?.openDetails ?? scope.toggleDetails),
      ],
      if (_actions?.feedback case (:final label, onTap: final submit?))
        (label, submit),
      if (!session.isLive) ...[
        if (_temporaryRate == null)
          ('临时 ${settings.shortcuts.holdRate}x', _startTemporary)
        else
          ('恢复倍速', () => _update(_stopTemporary)),
        ('播放速度', _rates),
      ],
      ('播放器音量', _volume),
      (
        session.commandVolume == 0 ? '取消静音' : '静音',
        () => unawaited(session.toggleMute()),
      ),
      if (!session.audioOnly) ('画面缩放与平移', _picture),
      if (_brightness.isNative) ('窗口亮度', () => unawaited(_adjustBrightness())),
      if (session.canListen || session.audioOnly)
        (
          session.audioOnly ? '返回视频' : '听视频',
          () => unawaited(session.setAudioOnly(!session.audioOnly)),
        ),
      if (!session.isLive)
        (
          '定时关闭',
          () => unawaited(showPlaybackSleepTimerDialog(context, session)),
        ),
      if (media != null && !session.isLive && media.audioTracks.isNotEmpty)
        (
          '音质',
          () => _choose('音质', [
            for (final track in media.audioTracks)
              (
                playbackAudioQualityLabel(track.quality),
                () => unawaited(session.changeAudioQuality(track.quality)),
              ),
          ]),
        ),
      if (session.voiceTracks.isNotEmpty)
        (
          '语音翻译',
          () => _choose('语音翻译', [
            for (final voice in [
              const PlaybackVoice.original(),
              ...session.voiceTracks,
            ])
              (
                playbackVoiceLabel(voice),
                () => unawaited(session.changeVoice(voice)),
              ),
          ]),
        ),
      if (!session.audioOnly && mini != null && !view.fullScreen)
        ('进入小窗', mini.onEnter),
      if (castRequestFor(session) != null)
        ('投屏', () => unawaited(view.onCast(context))),
      ('播放配置', () => unawaited(owner._openSettings(0))),
      if (!session.isLive && session.contentTarget is! OfflinePlaybackTarget)
        ('空降助手', () => unawaited(owner._openSettings(3))),
      ('实时播放信息', () => unawaited(owner._openSettings(4))),
      if (session.contentTarget is! OfflinePlaybackTarget)
        ('重新加载', () => unawaited(session.retry())),
    ]);
  }

  void _volume() => _choose('播放器音量', [
    ('提高 5%', () => unawaited(view.shortcuts.adjustVolume(5))),
    ('降低 5%', () => unawaited(view.shortcuts.adjustVolume(-5))),
    (
      session.commandVolume == 0 ? '取消静音' : '静音',
      () => unawaited(session.toggleMute()),
    ),
  ], stay: true);

  void _picture() {
    final controller = view.picture;
    void change({double zoom = 0, double dx = 0, double dy = 0}) {
      final current = controller.value;
      final scale = (current.scale + zoom).clamp(
        settings.playerShrinkVideo ? .75 : 1.0,
        2.0,
      );
      controller.value = (
        scale: scale,
        offset: Offset(
          (current.offset.dx + dx).clamp(.1 - scale, .9),
          (current.offset.dy + dy).clamp(.1 - scale, .9),
        ),
      );
    }

    _choose('画面缩放与平移', [
      ('放大', () => change(zoom: .1)),
      ('缩小', () => change(zoom: -.1)),
      ('向左', () => change(dx: -.05)),
      ('向右', () => change(dx: .05)),
      ('向上', () => change(dy: -.05)),
      ('向下', () => change(dy: .05)),
      ('还原画面', controller.reset),
    ], stay: true);
  }

  Future<void> _adjustBrightness() async {
    final revision = ++_brightnessRevision;
    try {
      final value = _brightnessValue ?? await _brightness.read();
      if (!mounted ||
          !_current ||
          revision != _brightnessRevision ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      _brightnessValue = value;
      void change(double delta) {
        if (!_current || revision != _brightnessRevision) return;
        final target = ((_brightnessValue ?? value) + delta).clamp(.01, 1.0);
        _brightnessValue = target;
        unawaited(
          _brightnessPump.submit(() async {
            if (_current && revision == _brightnessRevision) {
              try {
                await _brightness.set(target);
              } catch (_) {
                if (mounted && _current) showAppNotice(context, '无法调节窗口亮度');
              }
            }
          }),
        );
      }

      _choose('窗口亮度', [
        ('提高 5%', () => change(.05)),
        ('降低 5%', () => change(-.05)),
        ('恢复系统亮度', _resetBrightness),
      ], stay: true);
    } catch (_) {
      if (mounted && _current) showAppNotice(context, '此设备不支持窗口亮度调节');
    }
  }

  void _resetBrightness() {
    _brightnessRevision++;
    _brightnessPump.discardPending();
    if (_brightnessValue == null) return;
    _brightnessValue = null;
    unawaited(_brightness.reset().catchError((Object _) {}));
  }

  Future<void> _choose(
    String title,
    List<_TelevisionChoice> choices, {
    int selected = -1,
    bool stay = false,
  }) async {
    if (choices.isEmpty || !_current || owner._toolsDialogOpen) return;
    final source = _source, epoch = _epoch;
    bool valid() => _current && source == _source && epoch == _epoch;
    VoidCallback? action;
    await owner._openToolsDialog(
      (context, _) => Dialog(
        alignment: Alignment.centerRight,
        insetPadding: TelevisionScope.safeInsets(context),
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, item) in choices.indexed)
                      ListTile(
                        autofocus: index == 0,
                        minTileHeight: 48,
                        selected: index == selected,
                        title: Text(item.$1),
                        trailing: index == selected
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () {
                          if (!valid() ||
                              ModalRoute.isCurrentOf(context) != true) {
                            return;
                          }
                          if (stay) {
                            item.$2();
                          } else {
                            action = item.$2;
                            Navigator.pop(context);
                          }
                        },
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (mounted && valid() && ModalRoute.isCurrentOf(context) != false) {
      action?.call();
    }
  }
}
