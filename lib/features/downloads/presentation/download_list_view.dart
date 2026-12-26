import 'package:flutter/widgets.dart';

import '../../../shared/ui/sliver_cached_extent_list.dart';

final class DownloadListView extends ListView {
  DownloadListView({
    super.key,
    this.reuseExtents = true,
    required super.controller,
    required super.itemCount,
    required super.findChildIndexCallback,
    required super.itemBuilder,
  }) : super.builder(padding: listPadding);

  static const listPadding = EdgeInsets.fromLTRB(20, 16, 20, 72);
  static const cardPadding = EdgeInsets.all(14);

  // Measure outside the rows. Per-card layout callbacks can invalidate the
  // cached extents after a scrollbar jump.
  static double cardWidth(double width) =>
      width - listPadding.horizontal - cardPadding.horizontal;

  // Progress and speed can change an offscreen queue row's natural height.
  final bool reuseExtents;

  @override
  Widget buildChildLayout(BuildContext context) => SliverSafeArea(
    top: false,
    sliver: SliverCachedExtentList(
      delegate: childrenDelegate,
      cacheExtents: reuseExtents,
    ),
  );
}
