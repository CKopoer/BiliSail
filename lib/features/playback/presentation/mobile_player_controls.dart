import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/player_battery.dart';
import '../../../core/presentation/motion_preferences.dart';
import '../application/player_device_status.dart';

/// Dimensions are relative to the safe player rectangle. [availableHeight]
/// already excludes the measured expanded toolbar, even during its fade.
class MobilePlayerLayout {
  const MobilePlayerLayout({
    required this.size,
    required this.availableHeight,
    required this.fullScreen,
    required this.smallWindow,
    required this.social,
    this.subtitleTop = double.infinity,
    this.sponsorTop = double.infinity,
  });

  final Size size;
  final double availableHeight, subtitleTop, sponsorTop;
  final bool fullScreen, smallWindow, social;
  static const navigationHeight = 52.0;
  double get remaining => availableHeight - navigationHeight;
  bool get showInfo =>
      !social &&
      size.width >= 240 &&
      remaining >=
          (fullScreen
              ? 72
              : smallWindow
              ? 192
              : 144);
  // Subtitles span the picture. The skip action only occupies the right edge.
  double get _leftLimit => math.min(availableHeight, subtitleTop);
  double get _rightLimit => math.min(_leftLimit, sponsorTop);
  bool get showLock =>
      fullScreen &&
      size.width >= 280 &&
      remaining >= 112 &&
      _leftLimit >= navigationHeight + 64;
  bool get showCapture =>
      // The featured action rail occupies the right edge. Capture remains
      // available from More until the viewer hides the rail.
      !social &&
      (fullScreen ? showLock : size.width >= 320 && remaining >= 192) &&
      _rightLimit >= navigationHeight + 64;
  double get _sideLimit => showCapture ? _rightLimit : _leftLimit;

  bool canAddRow(double rowHeight) =>
      remaining - rowHeight >= (fullScreen ? 112 : 144) &&
      (!(showLock || showCapture) ||
          _sideLimit >= navigationHeight + rowHeight + 64);

  double sideCenter(double extraHeight) => (size.height / 2).clamp(
    navigationHeight + extraHeight + 32,
    _sideLimit - 32,
  );
}

class MobilePlayerControls extends ConsumerStatefulWidget {
  const MobilePlayerControls({
    super.key,
    required this.layout,
    required this.insets,
    this.systemStatusVisible = false,
    this.rateFeedback,
    required this.title,
    required this.viewers,
    this.wrapInformation,
    required this.leading,
    required this.tools,
    required this.buttons,
    required this.trailing,
    required this.onLock,
    required this.onCapture,
    required this.captureKey,
    required this.sidebar,
    this.editing = false,
    required this.active,
  });
  final MobilePlayerLayout layout;
  final EdgeInsets insets;
  final bool systemStatusVisible;
  final Widget? rateFeedback;
  final String title;
  final String? viewers;
  final Widget Function(Widget)? wrapInformation;
  final List<Widget> leading, buttons, trailing;
  final Widget Function(List<Widget>) tools;
  final VoidCallback? onLock, onCapture;
  final Key captureKey;
  final bool sidebar, active, editing;

  @override
  ConsumerState<MobilePlayerControls> createState() =>
      _MobilePlayerControlsState();
}

class _MobilePlayerControlsState extends ConsumerState<MobilePlayerControls> {
  AsyncValue<PlayerBattery?>? _lastBattery;

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final insets = widget.insets;
    final title = widget.title;
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context).style.copyWith(
      color: Colors.white,
      fontSize: 16,
      height: 1.25,
      fontWeight: FontWeight.w500,
      shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
    );
    final statusStyle = style.copyWith(
      fontSize: 13,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final viewerStyle = style.copyWith(fontSize: 12, color: Colors.white70);
    Size measure(String text, TextStyle textStyle) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: textStyle),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    }

    final width = layout.size.width;
    final fixed = (widget.leading.length + widget.trailing.length) * 40.0;
    final free = math.max(0.0, width - fixed - 6);
    final toolWidth = math.min(free, widget.buttons.length * 40.0);
    final inlineWidth = free - toolWidth - 16;
    final wantsTitle = !widget.editing && layout.showInfo && title.isNotEmpty;
    final titleMin = math.max(120.0, 8 * scaler.scale(16));
    final titleSize = wantsTitle ? measure(title, style) : Size.zero;
    final wantsTime =
        !widget.editing &&
        !widget.systemStatusVisible &&
        layout.fullScreen &&
        layout.showInfo;
    final clockWidth = wantsTime
        ? measure('88:88', statusStyle).width.ceilToDouble() + 2
        : 0.0;
    final batteryWidth = wantsTime
        ? measure('100%', statusStyle).width.ceilToDouble() + 40
        : 0.0;
    final rowHeight = math.max(30.0, titleSize.height.ceilToDouble() + 8);
    final need =
        (wantsTitle ? titleMin : 0) +
        (wantsTime ? clockWidth + batteryWidth + 12 : 0);
    final ownRow =
        (wantsTitle || wantsTime) &&
        (inlineWidth < need || titleSize.height > 44) &&
        width - 32 >= (wantsTitle ? titleMin : clockWidth) &&
        layout.canAddRow(rowHeight);
    final budget = ownRow ? width - 32 : inlineWidth;
    final showTitle =
        wantsTitle && budget >= titleMin && (ownRow || titleSize.height <= 44);
    final room = budget - (showTitle ? titleMin + 12 : 0);
    final showTime = wantsTime && room >= clockWidth;
    // Keep the last slot width while the toolbar fades. Releasing it early
    // changes the title's travel distance and restarts its animation.
    final fitsBattery = showTime && room >= clockWidth + batteryWidth;
    if (widget.active) {
      _lastBattery = fitsBattery ? ref.watch(playerBatteryProvider) : null;
    }
    final sample = fitsBattery ? _lastBattery : null;
    final battery = sample?.value;
    final reserveBattery = battery != null || sample?.isLoading == true;
    final statusWidth = showTime
        ? clockWidth + (reserveBattery ? batteryWidth : 0)
        : 0.0;
    final viewers = widget.viewers;
    final viewerLabel = viewers == null ? '' : '$viewers 人正在看';
    final viewerSize = viewers == null
        ? Size.zero
        : measure(viewerLabel, viewerStyle);
    final below =
        showTitle && !ownRow && titleSize.height + viewerSize.height + 1 <= 44;
    final viewerRoom = ownRow
        ? inlineWidth
        : (below ? inlineWidth : room) - statusWidth;
    Widget passive(Widget child) =>
        widget.wrapInformation?.call(child) ?? child;
    final viewer =
        viewers != null &&
            viewerSize.height <= 44 &&
            viewerRoom >= viewerSize.width + 12
        ? passive(
            Text(
              viewerLabel,
              key: const ValueKey('player-online-viewers'),
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: viewerStyle,
            ),
          )
        : null;

    Widget information() => Row(
      children: [
        if (showTitle)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ScrollingTitle(
                  text: title,
                  style: style,
                  width: titleSize.width,
                  height: titleSize.height,
                  active: widget.active,
                ),
                if (below && viewer != null) viewer,
              ],
            ),
          )
        else
          const Spacer(),
        if (!below && !ownRow && viewer != null)
          Padding(padding: const EdgeInsets.only(left: 8), child: viewer),
        if (showTime) ...[
          if (showTitle) const SizedBox(width: 12),
          if (reserveBattery)
            SizedBox(
              width: batteryWidth,
              child: battery == null
                  ? null
                  : Align(
                      heightFactor: 1,
                      alignment: Alignment.centerRight,
                      child: passive(
                        _BatteryIndicator(value: battery, style: statusStyle),
                      ),
                    ),
            ),
          passive(_PlayerClock(active: widget.active, style: statusStyle)),
        ],
      ],
    );
    final extra = ownRow ? rowHeight : 0.0;
    final center = layout.showLock || layout.showCapture
        ? layout.sideCenter(extra)
        : 0.0;
    return Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: insets.top + extra + MobilePlayerLayout.navigationHeight + 20,
          child: const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.black38, Colors.transparent],
                  stops: [0, .65, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              insets.left,
              insets.top,
              insets.right,
              20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ownRow)
                  SizedBox(
                    height: extra,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: information(),
                    ),
                  ),
                SizedBox(
                  height: MobilePlayerLayout.navigationHeight,
                  child: Row(
                    children: [
                      ...widget.leading,
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: ownRow
                              ? Align(
                                  alignment: Alignment.centerRight,
                                  child: viewer,
                                )
                              : information(),
                        ),
                      ),
                      if (toolWidth > 0)
                        SizedBox(
                          width: toolWidth,
                          child: widget.tools(widget.buttons),
                        ),
                      ...widget.trailing,
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.rateFeedback case final feedback?)
          Positioned(
            left: insets.left + 16,
            top: insets.top + extra + MobilePlayerLayout.navigationHeight,
            child: feedback,
          ),
        if (layout.showLock && widget.onLock != null)
          Positioned(
            left: insets.left + 12,
            top: insets.top + center - 24,
            child: _SideButton(
              label: '锁定播放控件',
              icon: Icons.lock_open_rounded,
              onPressed: widget.onLock!,
            ),
          ),
        if (layout.showCapture && widget.onCapture != null)
          Positioned(
            right: insets.right + (widget.sidebar ? 44 : 12),
            top: insets.top + center - 24,
            child: _SideButton(
              key: widget.captureKey,
              label: '截取当前画面',
              icon: Icons.photo_camera_outlined,
              onPressed: widget.onCapture!,
            ),
          ),
      ],
    );
  }
}

class _BatteryIndicator extends StatelessWidget {
  const _BatteryIndicator({required this.value, required this.style});
  final PlayerBattery value;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 10),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        RotatedBox(
          quarterTurns: 1,
          child: Icon(
            value.charging
                ? Icons.battery_charging_full
                : value.percent <= 10
                ? Icons.battery_alert
                : value.percent <= 25
                ? Icons.battery_1_bar
                : value.percent <= 50
                ? Icons.battery_3_bar
                : value.percent <= 80
                ? Icons.battery_5_bar
                : Icons.battery_full,
            size: 20,
            color: Colors.white,
            semanticLabel: value.charging ? '正在充电' : '电量',
          ),
        ),
        const SizedBox(width: 5),
        Text('${value.percent}%', style: style),
      ],
    ),
  );
}

class _PlayerClock extends ConsumerStatefulWidget {
  const _PlayerClock({required this.active, required this.style});
  final bool active;
  final TextStyle style;
  @override
  ConsumerState<_PlayerClock> createState() => _PlayerClockState();
}

class _PlayerClockState extends ConsumerState<_PlayerClock> {
  Timer? _timer;
  late DateTime _time;
  void _sync() {
    _timer?.cancel();
    _time = ref.read(playerClockProvider)();
    if (widget.active) {
      _timer = Timer(
        Duration(milliseconds: 60000 - _time.second * 1000 - _time.millisecond),
        () {
          if (mounted) setState(_sync);
        },
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_PlayerClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _sync();
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    "${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}",
    style: widget.style,
  );
}

class _ScrollingTitle extends StatelessWidget {
  const _ScrollingTitle({
    required this.text,
    required this.width,
    required this.height,
    required this.active,
    required this.style,
  });
  final String text;
  final TextStyle style;
  final double width, height;
  final bool active;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, bounds) {
        final travel = width - bounds.maxWidth;
        final moving = travel > 1 && !shouldReduceMotion(context);
        final textWidget = Text(
          text,
          key: const ValueKey('player-mobile-title'),
          style: style,
          maxLines: 1,
          softWrap: false,
          overflow: moving ? TextOverflow.visible : TextOverflow.ellipsis,
        );
        if (!moving) return textWidget;
        return SizedBox(
          width: bounds.maxWidth,
          height: height,
          child: _TitleMotion(
            key: ValueKey((text, travel)),
            travel: travel,
            active: active,
            child: textWidget,
          ),
        );
      },
    ),
  );
}

class _TitleMotion extends StatefulWidget {
  const _TitleMotion({
    super.key,
    required this.travel,
    required this.active,
    required this.child,
  });
  final double travel;
  final bool active;
  final Widget child;
  @override
  State<_TitleMotion> createState() => _TitleMotionState();
}

class _TitleMotionState extends State<_TitleMotion>
    with SingleTickerProviderStateMixin {
  late final _motion =
      AnimationController(
        vsync: this,
        duration: Duration(milliseconds: (widget.travel * 1000 / 30).ceil()),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) _wait();
      });
  Timer? _delay;
  void _wait() {
    _delay?.cancel();
    if (!widget.active) return;
    _delay = Timer(const Duration(seconds: 1), () {
      if (_motion.isCompleted) {
        _motion.reset();
        _wait();
      } else {
        _motion.forward();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _wait();
  }

  @override
  void didUpdateWidget(_TitleMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _motion.stop();
      _wait();
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipRect(
      child: AnimatedBuilder(
        animation: _motion,
        child: widget.child,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            colors: [
              _motion.value == 0 ? Colors.white : Colors.transparent,
              Colors.white,
              Colors.white,
              _motion.isCompleted ? Colors.white : Colors.transparent,
            ],
            stops: [0, 12 / rect.width, 1 - 12 / rect.width, 1],
          ).createShader(rect),
          child: Transform.translate(
            offset: Offset(-_motion.value * widget.travel, 0),
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

class _SideButton extends StatelessWidget {
  const _SideButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 48,
    child: IconButton(
      tooltip: label,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      icon: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0x66000000),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 22, color: Colors.white),
      ),
    ),
  );
}

/// This layer owns pointer input while locked. It remains reachable even
/// when rotating or resizing makes the original lock action ineligible.
class PlayerUnlockLayer extends StatelessWidget {
  const PlayerUnlockLayer({
    super.key,
    required this.onUnlock,
    required this.onSurfaceTap,
    required this.buttonVisibility,
    required this.onAccessibilityFocusChanged,
  });

  final VoidCallback onUnlock, onSurfaceTap;
  final Widget Function(Widget button) buttonVisibility;
  final ValueChanged<bool> onAccessibilityFocusChanged;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 48 || bounds.maxHeight < 48) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) onUnlock();
          });
        }
        return Stack(
          children: [
            Positioned.fill(
              child: Semantics(
                label: '解锁播放控件',
                button: true,
                onTap: onUnlock,
                onDidGainAccessibilityFocus: () =>
                    onAccessibilityFocusChanged(true),
                onDidLoseAccessibilityFocus: () =>
                    onAccessibilityFocusChanged(false),
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onSurfaceTap,
                  // A held touch must not count as a tap when released.
                  onLongPress: () {},
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(
                  left: (bounds.maxWidth - 48).clamp(0.0, 12.0),
                ),
                child: ExcludeSemantics(
                  child: buttonVisibility(
                    _SideButton(
                      label: '解锁播放控件',
                      icon: Icons.lock_rounded,
                      onPressed: onUnlock,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
