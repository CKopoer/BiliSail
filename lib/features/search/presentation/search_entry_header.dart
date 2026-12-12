import '../../../core/presentation/motion_preferences.dart';

import 'dart:async';

import '../../../domain/course_address.dart';

import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../../shared/ui/television_text_field.dart';
import '../application/search_discovery_controller.dart';
import 'search_discovery_panel.dart';

final class SearchEntryHeader extends StatefulWidget {
  const SearchEntryHeader({
    super.key,
    required this.controller,
    required this.onSearch,
    this.leading,
    this.trailing,
    this.navigation,
    this.inlineNavigation = false,
    this.integrated = false,
    this.expandedCenterX,
  });
  final TextEditingController controller;
  final ValueChanged<String> onSearch;
  final Widget? leading, trailing, navigation;
  final bool inlineNavigation;

  /// The window has already reserved space for its native buttons and account.
  final bool integrated;

  /// Center of the full toolbar in this widget's local coordinates.
  final double? expandedCenterX;

  @override
  State<SearchEntryHeader> createState() => _SearchEntryHeaderState();
}

final class _SearchEntryHeaderState extends State<SearchEntryHeader> {
  final _overlay = OverlayPortalController();
  final _focus = FocusNode();
  final _tapGroup = Object();
  bool _open = false;
  bool _searchPageOpen = false;
  bool _useSearchPage = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (_focus.hasFocus && !_useSearchPage) _show();
  }

  void _show() {
    if (_open) return;
    setState(() => _open = true);
    _overlay.show();
  }

  void _close() {
    if (!_open) return;
    _overlay.hide();
    _focus.unfocus();
    setState(() => _open = false);
  }

  void _submit(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    _close();
    widget.controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    if (CourseAddress.parse(Uri.tryParse(query)) != null) {
      widget.onSearch(query);
      return;
    }
    unawaited(
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(searchDiscoveryControllerProvider.notifier).remember(query),
    );
    widget.onSearch(query);
  }

  Future<void> _openSearchPage() async {
    if (_searchPageOpen) return;
    _searchPageOpen = true;
    final television = TelevisionScope.active(context);
    if (!television) _focus.unfocus();
    final container = ProviderScope.containerOf(context, listen: false);
    final owner = widget.controller;
    final scope = container.read(searchHistoryScopeProvider);
    bool current() =>
        mounted &&
        identical(widget.controller, owner) &&
        (context.getInheritedWidgetOfExactType<WorkspaceActivity>()?.active ??
            true) &&
        container.read(searchHistoryScopeProvider) == scope;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: Theme.of(context).platform != TargetPlatform.iOS,
        builder: (context) => UncontrolledProviderScope(
          container: container,
          child: _SearchPage(
            television: television,
            current: current,
            initialQuery: widget.controller.text,
            onChanged: (value) {
              if (current()) owner.text = value;
            },
          ),
        ),
      ),
    );
    _searchPageOpen = false;
    if (!mounted || !current()) return;
    if (result != null) {
      _submit(result);
    } else if (television && ModalRoute.isCurrentOf(context) != false) {
      _focus.requestFocus();
    }
  }

  @override
  void didUpdateWidget(covariant SearchEntryHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _close();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final television = TelevisionScope.active(context);
      final useSearchPage = _useSearchPage =
          television ||
          WindowSizePolicy.isMobile(Theme.of(context).platform) ||
          (!widget.integrated &&
              constraints.maxWidth < WindowSizePolicy.expandedWidth);
      if (useSearchPage && _open) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _useSearchPage) _close();
        });
      }
      if (television) return _televisionHeader(context, constraints.maxWidth);
      final inline = widget.inlineNavigation || widget.integrated;
      final duration = shouldReduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 260);
      final toolWidth = widget.integrated
          ? (constraints.maxWidth * .33).clamp(140.0, 310.0)
          : inline
          ? (constraints.maxWidth >= 1300 ? 470.0 : 380.0)
          : constraints.maxWidth;
      final hint = !widget.integrated || _open || toolWidth >= 240
          ? '搜索视频、UP 主、番剧'
          : toolWidth >= 180
          ? '搜索视频、UP 主'
          : '搜索';
      final searchButton = IconButton(
        tooltip: '搜索',
        onPressed: useSearchPage
            ? _openSearchPage
            : () => widget.controller.text.trim().isEmpty
                  ? _show()
                  : _submit(widget.controller.text),
        icon: const Icon(BiliIcons.search, size: 18),
      );
      final pill = widget.integrated
          ? OutlineInputBorder(
              borderRadius: BorderRadius.circular(20),
              borderSide: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            )
          : null;
      final tools = Row(
        children: [
          Expanded(
            child: OverlayPortal.overlayChildLayoutBuilder(
              controller: _overlay,
              overlayChildBuilder: _buildOverlay,
              child: TapRegion(
                groupId: _tapGroup,
                onTapOutside: (_) => _close(),
                child: SizedBox(
                  height: 36,
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.escape): _close,
                    },
                    child: _SearchFieldScrollBoundary(
                      child: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: widget.controller,
                        builder: (context, value, child) => TextField(
                          key: const ValueKey('workspace-search'),
                          controller: widget.controller,
                          focusNode: _focus,
                          contextMenuBuilder: _buildContextMenu,
                          readOnly: useSearchPage,
                          enableInteractiveSelection: !useSearchPage,
                          onTap: useSearchPage ? _openSearchPage : _show,
                          textInputAction: TextInputAction.search,
                          style: const TextStyle(fontSize: 13),
                          onSubmitted: _submit,
                          decoration: InputDecoration(
                            hintText: hint,
                            prefixIcon: widget.integrated ? searchButton : null,
                            fillColor: widget.integrated
                                ? Theme.of(context).colorScheme.surface
                                : null,
                            filled: widget.integrated ? true : null,
                            enabledBorder: pill,
                            focusedBorder: pill?.copyWith(
                              borderSide: BorderSide(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                            ),
                            suffixIcon: widget.integrated && value.text.isEmpty
                                ? null
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (value.text.isNotEmpty)
                                        IconButton(
                                          tooltip: '清空输入',
                                          onPressed: () {
                                            widget.controller.clear();
                                            if (!useSearchPage) {
                                              _focus.requestFocus();
                                            }
                                          },
                                          icon: const Icon(
                                            Icons.close,
                                            size: 18,
                                          ),
                                        ),
                                      if (!widget.integrated) searchButton,
                                    ],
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
          if (widget.trailing case final trailing?)
            _collapsingTool(trailing, inline: inline, duration: duration),
        ],
      );
      return SizedBox(
        height: inline ? 58 : 52,
        child: Stack(
          children: [
            if (inline && widget.navigation != null)
              Positioned.fill(
                left: toolWidth,
                child: IgnorePointer(
                  ignoring: _open,
                  child: ExcludeFocus(
                    excluding: _open,
                    child: ExcludeSemantics(
                      excluding: _open,
                      child: TweenAnimationBuilder<double>(
                        duration: duration,
                        tween: Tween(end: _open ? 1 : 0),
                        builder: (context, value, child) => Opacity(
                          opacity: 1 - value,
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: value * 5,
                              sigmaY: value * 5,
                            ),
                            child: child,
                          ),
                        ),
                        child: widget.integrated
                            ? Center(child: widget.navigation)
                            : widget.navigation,
                      ),
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    ?widget.leading,
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, searchConstraints) {
                          final available = searchConstraints.maxWidth;
                          final leadingWidth =
                              constraints.maxWidth - available - 20;
                          final collapsedWidth = toolWidth - 20 - leadingWidth;
                          final center =
                              (widget.expandedCenterX ??
                                  constraints.maxWidth / 2) -
                              leadingWidth -
                              10;
                          // Narrow the field symmetrically before letting the
                          // nearest control push it off center in small windows.
                          final centeredWidth =
                              2.0 * math.min(center, available - center);
                          final expandedWidth = math.min(
                            available,
                            centeredWidth.clamp(180.0, 460.0),
                          );
                          final expandedLeft = (center - expandedWidth / 2)
                              .clamp(0.0, available - expandedWidth);
                          // Animate only opening and closing. A resize or a
                          // native fullscreen change moves the slot immediately.
                          return TweenAnimationBuilder<double>(
                            duration: duration,
                            curve: Curves.easeInOutCubic,
                            tween: Tween(end: inline && _open ? 1 : 0),
                            builder: (_, t, _) => Stack(
                              children: [
                                Positioned(
                                  left: expandedLeft * t,
                                  width:
                                      collapsedWidth +
                                      (expandedWidth - collapsedWidth) * t,
                                  top: 0,
                                  bottom: 0,
                                  child: tools,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget _televisionHeader(BuildContext context, double width) {
    final textSize = MediaQuery.textScalerOf(context).scale(16);
    final header = SizedBox(
      height: math.max(52, textSize * 1.3 + 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            ?widget.leading,
            Expanded(
              child: CallbackShortcuts(
                // Keep the familiar Up shortcut from a channel to search.
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowUp):
                      _focus.requestFocus,
                },
                child: widget.navigation ?? const SizedBox.shrink(),
              ),
            ),
            const SizedBox(width: 6),
            TelevisionSearchButton(
              key: const ValueKey('workspace-search'),
              focusNode: _focus,
              iconOnly: width < 540,
              onPressed: _openSearchPage,
            ),
            ?widget.trailing,
          ],
        ),
      ),
    );
    // A narrow split screen may leave less than one tab between the back,
    // account, search and interface buttons. Keep all targets reachable.
    const minimumWidth = 320.0;
    return width >= minimumWidth
        ? header
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: minimumWidth, child: header),
          );
  }

  // The toolbar lives in a separate overlay. Treat its pointer downs as
  // inside this search entry so they don't close it before the action runs.
  Widget _buildContextMenu(BuildContext context, EditableTextState state) =>
      TapRegion(
        groupId: _tapGroup,
        child: AdaptiveTextSelectionToolbar.editableText(
          editableTextState: state,
        ),
      );

  Widget _buildOverlay(BuildContext context, OverlayChildLayoutInfo info) {
    final rect = MatrixUtils.transformRect(
      info.childPaintTransform,
      Offset.zero & info.childSize,
    );
    // Scaffold consumes the keyboard inset for its body. The portal still
    // paints in the Navigator's overlay, which retains the scaled view inset.
    final overlayMedia = Overlay.of(context).context
        .getElementForInheritedWidgetOfExactType<MediaQuery>();
    final keyboardInset = overlayMedia == null
        ? MediaQuery.viewInsetsOf(context).bottom
        : (context.dependOnInheritedElement(
            overlayMedia,
          ) as MediaQuery).data.viewInsets.bottom;
    final height = math.max(
      0.0,
      math.min(
        520.0,
        info.overlaySize.height - keyboardInset - rect.bottom - 16,
      ),
    );
    return Positioned(
      left: rect.left,
      top: rect.bottom + 6,
      width: rect.width,
      child: Visibility(
        visible: height > 0,
        maintainState: true,
        child: TapRegion(
          groupId: _tapGroup,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _close,
              },
              child: Material(
                elevation: 8,
                shadowColor: Colors.black26,
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: SearchDiscoveryPanel(
                  controller: widget.controller,
                  onSearch: _submit,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _collapsingTool(
    Widget child, {
    required bool inline,
    required Duration duration,
  }) => TweenAnimationBuilder<double>(
    duration: duration,
    tween: Tween(end: inline && _open ? 0 : 1),
    child: child,
    builder: (context, value, child) => ClipRect(
      child: Align(
        widthFactor: value,
        child: IgnorePointer(
          ignoring: inline && _open,
          child: ExcludeFocus(
            excluding: inline && _open,
            child: Opacity(opacity: value, child: child),
          ),
        ),
      ),
    ),
  );
}

final class _SearchFieldScrollBoundary extends SingleChildRenderObjectWidget {
  const _SearchFieldScrollBoundary({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSearchFieldScrollBoundary();
}

final class _RenderSearchFieldScrollBoundary extends RenderProxyBox {
  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    // The entry is already visible when tapped. Let the field scroll its own
    // text, but keep caret reveal requests out of the page's nested scroll view.
  }
}

final class _SearchPage extends StatefulWidget {
  const _SearchPage({
    required this.initialQuery,
    required this.onChanged,
    required this.television,
    required this.current,
  });
  final String initialQuery;
  final ValueChanged<String> onChanged;
  final bool television;
  final bool Function() current;
  @override
  State<_SearchPage> createState() => _SearchPageState();
}

final class _SearchPageState extends State<_SearchPage> {
  late final _text = TextEditingController(text: widget.initialQuery);
  (Size, double)? _safeAreaViewport;
  late EdgeInsets _safeAreaPadding;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => widget.onChanged(_text.text));
  }

  void _submit(String value) {
    if (value.trim().isNotEmpty) Navigator.of(context).pop(value.trim());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final viewport = (media.size, media.devicePixelRatio);
    // Android can change side system-bar insets with the IME. Keep the
    // resting safe area for this viewport and let Scaffold avoid the keyboard.
    if (_safeAreaViewport != viewport || media.viewInsets.bottom == 0) {
      _safeAreaViewport = viewport;
      _safeAreaPadding = media.viewPadding;
    }
    return MediaQuery(
      data: media.copyWith(
        padding: _safeAreaPadding.copyWith(bottom: media.padding.bottom),
        viewPadding: _safeAreaPadding.copyWith(
          bottom: media.viewPadding.bottom,
        ),
      ),
      child: widget.television
          ? SafeArea(
              minimum: TelevisionScope.safeInsets(context),
              child: _buildScaffold(context),
            )
          : _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) => Scaffold(
    key: const ValueKey('search-discovery-page'),
    appBar: AppBar(
      leading: BackButton(onPressed: () => Navigator.of(context).pop()),
      titleSpacing: 0,
      title: widget.television
          ? TelevisionTextField(
              key: const ValueKey('search-page-input'),
              controller: _text,
              label: '搜索视频、UP 主、番剧',
              autofocus: true,
              fallbackHint: '清空后可选择历史或热搜，输入后可选择联想词。',
              stillCurrent: widget.current,
            )
          : ValueListenableBuilder<TextEditingValue>(
              valueListenable: _text,
              builder: (context, value, child) => TextField(
                key: const ValueKey('search-page-input'),
                controller: _text,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: _submit,
                decoration: InputDecoration(
                  hintText: '搜索视频、UP 主、番剧',
                  suffixIcon: value.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空输入',
                          onPressed: _text.clear,
                          icon: const Icon(Icons.close, size: 18),
                        ),
                ),
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => _submit(_text.text),
          child: const Text('搜索'),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: SearchDiscoveryPanel(controller: _text, onSearch: _submit),
    ),
  );
}
