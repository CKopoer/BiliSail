import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/dynamic/application/dynamic_content_state.dart';
import '../../features/settings/application/settings_controller.dart';
import 'state_view.dart';

import '../../domain/dynamic_post.dart';
import '../../domain/user.dart';
import '../../domain/video.dart';
import 'dynamic_post_card.dart';
import '../../core/presentation/television_scope.dart';
import '../../core/presentation/television_grid_focus.dart';
import 'paged_scroll_viewport.dart';
import 'sliver_cached_extent_list.dart';
import 'dynamic_post_interactions.dart';
import 'television_browse_card.dart';
import 'widget_measurement.dart';

/// Natural-height, lazy dynamic cards with a known extent for every loaded post.
/// SliverList's visible-row average is unsuitable for heterogeneous dynamic
/// cards: it changes the scrollbar range whenever a different row is visible.
class SliverDynamicPostList extends ConsumerWidget {
  const SliverDynamicPostList({
    super.key,
    required this.posts,
    this.spacing = 16,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onLogin,
    this.pinnedFirst = false,
  });

  final List<DynamicPost> posts;
  final double spacing;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onLogin;
  final bool pinnedFirst;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = ref.watch(dynamicContentProvider);
    final pinned = {
      for (final p in content.posts.values)
        if (p.pinned && p.authorId != null) p.authorId!.value: p.id,
    };
    final filter = ref.watch(savedDynamicFilterProvider);
    final visible = <DynamicPost>[];
    var filtered = false;
    for (final post in posts) {
      if (content.hidden(post)) continue;
      final current = content.posts[post.id] ?? post;
      if (current.blockedBy(filter)) {
        filtered = true;
      } else {
        visible.add(current);
      }
    }
    if (filtered && visible.isEmpty) {
      return const SliverToBoxAdapter(
        child: StateView.empty(message: '已过滤当前列表中的全部动态'),
      );
    }
    for (var i = 0; i < visible.length; i++) {
      final p = visible[i], chosen = pinned[p.authorId?.value];
      if (p.pinned && chosen != null && chosen != p.id) {
        visible[i] = p.withManagement(pinned: false);
      }
    }
    final ordered = pinnedFirst
        ? [
            ...visible.where((p) => p.pinned),
            ...visible.where((p) => !p.pinned),
          ]
        : visible;
    return _RetainedDynamicPostList(
      posts: ordered,
      spacing: spacing,
      onOpenUser: onOpenUser,
      onOpenVideo: onOpenVideo,
      onOpenLink: onOpenLink,
      onLogin: onLogin,
    );
  }
}

class _RetainedDynamicPostList extends StatefulWidget {
  const _RetainedDynamicPostList({
    required this.posts,
    required this.spacing,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onLogin,
  });
  final List<DynamicPost> posts;
  final double spacing;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onLogin;
  @override
  State<_RetainedDynamicPostList> createState() =>
      _SliverDynamicPostListState();
}

class _SliverDynamicPostListState extends State<_RetainedDynamicPostList> {
  static const _maxRowWidth = 780.0;
  final _extents = <String, (DynamicPost, double)>{};
  late final _expansionState = DynamicPostExpansionState(
    onSettled: _disclosureSettled,
  );
  final _awaitingLayout = <String>{};
  double? _width;
  Widget? _sliver;
  Object? _textLayout;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_invalidateLayout);
  }

  void _invalidateLayout() {
    if (!mounted) return;
    setState(() {
      _extents.clear();
      _sliver = null;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Insets, viewport height and page activity do not change card heights.
    // In particular, opening an IME elsewhere must not synchronously measure
    // every loaded post in each retained/offstage dynamic list again.
    final defaults = DefaultTextStyle.of(context);
    final textLayout = (
      Theme.of(context),
      TelevisionScope.active(context),
      MediaQuery.textScalerOf(context),
      MediaQuery.boldTextOf(context),
      Directionality.of(context),
      Localizations.localeOf(context),
      defaults.style,
      defaults.textAlign,
      defaults.softWrap,
      defaults.overflow,
      defaults.maxLines,
      defaults.textWidthBasis,
      defaults.textHeightBehavior,
    );
    if (_textLayout != textLayout) {
      _textLayout = textLayout;
      _extents.clear();
      _sliver = null;
    }
  }

  @override
  void didUpdateWidget(_RetainedDynamicPostList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sliver = null;
    if (oldWidget.spacing != widget.spacing ||
        (oldWidget.onOpenLink == null) != (widget.onOpenLink == null)) {
      _extents.clear();
    }
    if (identical(oldWidget.posts, widget.posts)) return;
    final ids = <String>{};
    void retainOriginals(DynamicPost post, int depth) {
      ids.add(post.id);
      if (post.original case final original? when depth < 2) {
        retainOriginals(original, depth + 1);
      }
    }

    for (final post in widget.posts) {
      retainOriginals(post, 0);
    }
    _expansionState.retain(ids);
    _extents.removeWhere((id, _) => !ids.contains(id));
  }

  Widget _row(Widget card) => Padding(
    padding: EdgeInsets.only(bottom: widget.spacing),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _maxRowWidth),
        child: card,
      ),
    ),
  );

  // A recycled or kept-alive row can finish animating outside sliver layout.
  // Only remeasure if the row didn't report its settled height this frame.
  void _disclosureSettled(String id) {
    _awaitingLayout.add(id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_awaitingLayout.remove(id)) return;
      final before = _extents.length;
      _extents.removeWhere((_, row) {
        final post = row.$1;
        return post.id == id ||
            post.original?.id == id ||
            post.original?.original?.id == id;
      });
      if (_extents.length != before) setState(() => _sliver = null);
    });
  }

  void _recordSize(
    DynamicPost post,
    int index,
    Float64List offsets,
    double height,
  ) {
    if (_awaitingLayout.isNotEmpty) {
      _awaitingLayout.remove(post.id);
      _awaitingLayout.remove(post.original?.id);
      _awaitingLayout.remove(post.original?.original?.id);
    }
    final previous = _extents[post.id];
    if (previous == null ||
        !identical(previous.$1, post) ||
        (previous.$2 - height).abs() < .01) {
      return;
    }
    // The sliver is already laying out this row. Correct the offsets used for
    // jumps and the scrollbar before it estimates the total, without replacing
    // its delegate or rebuilding neighbouring cards on each animation tick.
    final delta = height - previous.$2;
    _extents[post.id] = (post, height);
    for (var i = index + 1; i < offsets.length; i++) {
      offsets[i] += delta;
    }
  }

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      final width = math.min(constraints.crossAxisExtent, _maxRowWidth);
      if (_width != width) {
        _width = width;
        _extents.clear();
        _sliver = null;
      }
      final cached = _sliver;
      if (cached != null) return cached;

      final tv = TelevisionScope.active(context);
      final missing = widget.posts.where(
        (post) => !identical(_extents[post.id]?.$1, post),
      );
      if (missing.isNotEmpty) {
        final measurement = WidgetMeasurement(context, width);
        try {
          for (final post in missing) {
            // The detached tree has neither TelevisionScope nor the
            // focus border reserved by TelevisionBrowseCard on each side.
            final card = DynamicPostCard.forLayout(
              television: tv,
              key: ValueKey(post.id),
              post: post,
              expansionState: _expansionState,
              onOpenLink: widget.onOpenLink,
            );
            final height = measurement.height(
              _row(
                tv
                    ? Padding(
                        padding: TelevisionBrowseCard.contentInsets,
                        child: card,
                      )
                    : card,
              ),
            );
            _extents[post.id] = (post, height);
          }
        } finally {
          measurement.dispose();
        }
      }
      final offsets = Float64List(widget.posts.length + 1);
      final indices = <String, int>{};
      for (final (index, post) in widget.posts.indexed) {
        offsets[index + 1] = offsets[index] + _extents[post.id]!.$2;
        indices[post.id] = index;
      }
      final list = SliverCachedExtentList.measured(
        offsets: offsets,
        delegate: _KnownExtentDelegate(
          (context, index) {
            final post = widget.posts[index];
            final child = _ObserveHeight(
              key: ValueKey(post.id),
              onHeight: (height) => _recordSize(post, index, offsets, height),
              child: _row(
                InteractiveDynamicPostCard(
                  key: ValueKey(post.id),
                  post: post,
                  expansionState: _expansionState,
                  onOpenUser: widget.onOpenUser,
                  onOpenVideo: widget.onOpenVideo,
                  onOpenLink: widget.onOpenLink,
                  onLogin: widget.onLogin,
                ),
              ),
            );
            if (!tv) return child;
            return TelevisionGridCell(
              key: ValueKey(post.id),
              index: index,
              child: child,
            );
          },
          childCount: widget.posts.length,
          findChildIndexCallback: (key) =>
              key is ValueKey<String> ? indices[key.value] : null,
          offsets: offsets,
        ),
      );
      final posts = widget.posts;
      return _sliver = tv
          ? TelevisionGridRegion(
              columns: 1,
              itemCount: posts.length,
              identityAt: (i) => posts[i].id,
              loadMore: () => PagedScrollViewport.requestMore(context),
              child: list,
            )
          : list;
    },
  );

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_invalidateLayout);
    super.dispose();
  }
}

class _KnownExtentDelegate extends SliverChildBuilderDelegate {
  _KnownExtentDelegate(
    super.builder, {
    required super.childCount,
    required super.findChildIndexCallback,
    required this.offsets,
  });

  final Float64List offsets;

  @override
  double estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => offsets.last;
}

class _ObserveHeight extends SingleChildRenderObjectWidget {
  const _ObserveHeight({
    super.key,
    required this.onHeight,
    required super.child,
  });

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderObserveHeight(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderObserveHeight renderObject,
  ) {
    renderObject.onHeight = onHeight;
  }
}

class _RenderObserveHeight extends RenderProxyBox {
  _RenderObserveHeight(this.onHeight);

  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}
