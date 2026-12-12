import 'package:material_ui/material_ui.dart';

import '../../core/presentation/public_image_variant.dart';
import '../../core/presentation/television_scope.dart';
import '../../domain/dynamic_post.dart';
import '../../domain/user.dart';
import '../../domain/video.dart';
import '../../features/dynamic/domain/dynamic_link.dart';
import 'image_viewer.dart';
import 'dynamic_content_card.dart';
import 'dynamic_post_text.dart';
export 'dynamic_post_text.dart' show DynamicPostExpansionState;
import 'interaction_icon.dart';
import 'post_author_header.dart';
import 'post_card_surface.dart';
import 'video_card.dart';
import 'app_network_image.dart';
import 'workspace_link.dart';

/// Dynamic content; navigation and account actions belong to the owning feature.
class DynamicPostCard extends StatelessWidget {
  const DynamicPostCard({
    super.key,
    required this.post,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onOpenDetail,
    this.onShare,
    this.onComment,
    this.onLike,
    this.onMore,
    this.liked,
    this.likeCount,
    this.repostCount,
    this.busy = false,
    this.expansionState,
    this.inDetail = false,
    this.autofocusPictures = false,
    this.contentCardBuilder,
  }) : _layoutOnly = false,
       _measureForTv = false;

  /// Uses the same layout without image requests or account state subscriptions.
  /// Only the detached extent measurement tree should use this constructor.
  const DynamicPostCard.forLayout({
    super.key,
    required this.post,
    this.onOpenLink,
    this.expansionState,
    bool television = false,
  }) : _layoutOnly = true,
       _measureForTv = television,
       inDetail = false,
       autofocusPictures = false,
       onOpenUser = null,
       onOpenVideo = null,
       onOpenDetail = null,
       onShare = null,
       onComment = null,
       onLike = null,
       onMore = null,
       liked = null,
       likeCount = null,
       repostCount = null,
       busy = false,
       contentCardBuilder = null;

  final bool _layoutOnly, _measureForTv;
  final bool inDetail;
  final bool autofocusPictures;
  final DynamicPostExpansionState? expansionState;
  final DynamicPost post;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onOpenDetail;
  final VoidCallback? onShare, onComment, onLike;
  final VoidCallback? onMore;
  final bool? liked;
  final int? likeCount, repostCount;
  final bool busy;
  final Widget? Function(DynamicPost, DynamicContentCard)? contentCardBuilder;

  @override
  Widget build(BuildContext context) => PostCardSurface(
    onTap: onOpenDetail,
    onMore: onMore,
    child: _PostBody(
      tv: !inDetail && (_measureForTv || TelevisionScope.active(context)),
      post: post,
      contentCardBuilder: contentCardBuilder,
      inDetail: inDetail,
      autofocusPictures: autofocusPictures,
      onOpenDetail: onOpenDetail,
      layoutOnly: _layoutOnly,
      expansionState: expansionState,
      onOpenUser: onOpenUser,
      onOpenVideo: onOpenVideo,
      onOpenLink: onOpenLink,
      onMore: onMore,
      actions: _DynamicActions(
        post: post,
        onShare: onShare,
        onComment: onComment,
        onLike: onLike,
        liked: liked ?? post.liked,
        likeCount: likeCount ?? post.likeCount,
        repostCount: repostCount ?? post.repostCount,
        busy: busy,
      ),
    ),
  );
}

class _PostBody extends StatelessWidget {
  const _PostBody({
    required this.tv,
    required this.post,
    this.onOpenUser,
    this.onOpenVideo,
    this.onOpenLink,
    this.onOpenDetail,
    this.onMore,
    this.depth = 0,
    this.actions,
    this.layoutOnly = false,
    this.inDetail = false,
    this.autofocusPictures = false,
    this.expansionState,
    this.contentCardBuilder,
  });
  final DynamicPost post;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<Uri>? onOpenLink;
  final VoidCallback? onOpenDetail;
  final VoidCallback? onMore;
  final int depth;
  final Widget? actions;
  final bool layoutOnly, inDetail, tv;
  final bool autofocusPictures;
  final DynamicPostExpansionState? expansionState;
  final Widget? Function(DynamicPost, DynamicContentCard)? contentCardBuilder;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final userId = post.authorId;
    final video = post.video;
    final original = post.original;
    final topic = post.topic;
    final topicTarget = topic == null
        ? null
        : dynamicTopicDestination(
            id: topic.id,
            name: topic.name,
            url: topic.url,
          );
    final openAuthor = userId != null && onOpenUser != null
        ? () => onOpenUser!(userId)
        : null;
    final openTopic = topicTarget == null || onOpenLink == null
        ? null
        : () => onOpenLink!(topicTarget);
    final openVideo = video == null || onOpenVideo == null
        ? null
        : () => onOpenVideo!(video);
    final link = post.linkUrl;
    final openLink = link != null && onOpenLink != null
        ? () => onOpenLink!(link)
        : null;
    final time = post.publishText.isNotEmpty
        ? post.publishText
        : post.publishedAt?.toLocal().toString().split('.').first ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: PostAuthorHeader(
                name: post.authorName,
                fallbackName: '动态',
                subtitle: [
                  time,
                  post.actionText,
                ].where((s) => s.isNotEmpty).join(' · '),
                avatarUrl: layoutOnly ? null : post.authorAvatarUrl,
                pendantUrl: layoutOnly ? null : post.authorPendantUrl,
                avatarRadius: depth == 0 ? 20 : 14,
                onOpenAuthor: openAuthor,
              ),
            ),
            if (depth == 0 && !inDetail)
              IconButton(
                tooltip: '查看动态详情',
                onPressed: onOpenDetail,
                icon: const Icon(Icons.chevron_right, size: 20),
              ),
            if (depth == 0)
              IconButton(
                tooltip: '更多动态操作',
                onPressed: onMore,
                icon: const Icon(Icons.more_horiz, size: 20),
              ),
          ],
        ),
        if (topic != null) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              label: '查看话题 ${topic.name}',
              button: true,
              // RawChip's Ink decoration requires a mounted render tree.
              // Keep this pill safe for the detached list extent measurement.
              child: Material(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  onTap: openTopic,
                  onTertiaryTapUp: WorkspaceLinkScope.middleClick(
                    context,
                    openTopic,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tag, size: 18, color: scheme.primary),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            topic.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: scheme.primary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (post.badge.isNotEmpty || post.typeLabel.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            [post.badge, post.typeLabel].where((s) => s.isNotEmpty).join(' · '),
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: scheme.primary),
          ),
        ],
        if (post.pinned || post.onlySelf)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              [if (post.pinned) '置顶', if (post.onlySelf) '仅自己可见'].join(' · '),
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: scheme.primary),
            ),
          ),
        if (post.title.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            post.title,
            style: PostCardSurface.titleStyleOf(context, inDetail: inDetail),
          ),
        ],
        if (post.text.isNotEmpty || post.spans.isNotEmpty) ...[
          SizedBox(height: tv ? 6 : 12),
          DynamicPostText(
            post: post,
            inDetail: inDetail,
            layoutOnly: layoutOnly,
            expansionState: expansionState,
            onOpenUser: onOpenUser,
            onOpenLink: onOpenLink,
          ),
        ],
        if (post.articleAddress case final address?
            when !post.contentCards.any(
              (card) => card.kind == DynamicCardKind.article,
            ))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onOpenLink == null
                  ? null
                  : () => onOpenLink!(address.webUri),
              child: const Text('阅读全文'),
            ),
          ),
        if (post.unavailable && post.text.isEmpty && post.spans.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('原动态已不可用'),
          ),
        if (video != null) ...[
          SizedBox(height: tv ? 8 : 12),
          Material(
            color: scheme.surfaceContainerHighest.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: openVideo,
              onTertiaryTapUp: WorkspaceLinkScope.middleClick(
                context,
                openVideo,
              ),
              child: _VideoPreview(
                video: video,
                tv: tv,
                layoutOnly: layoutOnly,
              ),
            ),
          ),
        ],
        if (post.imageUrls.isNotEmpty) ...[
          SizedBox(height: tv ? 8 : 12),
          if (post.imageUrls.length == 1)
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 320,
                  maxHeight: tv ? 140 : 360,
                ),
                // Image loading and visibility must never change the sliver's
                // geometry. Missing metadata keeps a square slot even after
                // decoding; the contained image can still use its own ratio.
                child: AspectRatio(
                  aspectRatio: _pictureAspectRatio(post, post.imageUrls.first),
                  child: _picture(
                    context,
                    post.imageUrls.first,
                    images: post.imageUrls,
                    imageIndex: 0,
                    autofocus: autofocusPictures,
                    decodeWidth: 960,
                    layoutOnly: layoutOnly,
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final count = post.imageUrls.length;
                final columns = tv
                    ? (constraints.maxWidth / 84).floor().clamp(
                        1,
                        count.clamp(1, 6),
                      )
                    : count == 4
                    ? 2
                    : 3;
                final tvTile = count <= columns ? 140.0 : 68.0;
                final gridWidth = constraints.maxWidth.clamp(
                  0.0,
                  tv
                      ? columns * tvTile + (columns - 1) * 6
                      : columns == 2
                      ? 300.0
                      : 400.0,
                );
                final width = (gridWidth - (columns - 1) * 6) / columns;
                return Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: gridWidth,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final (index, image)
                            in post.imageUrls.take(18).indexed)
                          SizedBox.square(
                            dimension: width,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: _picture(
                                context,
                                image,
                                images: post.imageUrls,
                                imageIndex: index,
                                autofocus: autofocusPictures && index == 0,
                                fit: BoxFit.cover,
                                decodeWidth: 520,
                                layoutOnly: layoutOnly,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
        for (final card in post.contentCards) ...[
          const SizedBox(height: 10),
          contentCardBuilder?.call(post, card) ??
              DynamicContentCardView(
                card: card,
                inlineCover: tv,
                onOpenLink: onOpenLink,
                layoutOnly: layoutOnly,
              ),
        ],
        if (post.notice.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            post.notice,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
        if (post.contentCards.isEmpty && post.linkTitle.isNotEmpty) ...[
          const SizedBox(height: 12),
          InkWell(
            onTap: openLink,
            onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, openLink),
            child: Container(
              padding: const EdgeInsets.all(12),
              color: scheme.surfaceContainerHighest,
              child: Row(
                children: [
                  if (post.linkCoverUrl != null) ...[
                    SizedBox.square(
                      dimension: 64,
                      child: _image(
                        post.linkCoverUrl,
                        fit: BoxFit.cover,
                        layoutOnly: layoutOnly,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.linkTitle,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (post.linkDescription.isNotEmpty)
                          Text(
                            post.linkDescription,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (original != null && depth >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextButton(
              onPressed: onOpenLink == null
                  ? null
                  : () => onOpenLink!(
                      Uri.https('t.bilibili.com', '/${original.id}'),
                    ),
              child: const Text('更多转发内容请在原动态查看'),
            ),
          ),
        if (original != null && depth < 2) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: _PostBody(
              tv: tv,
              post: original,
              autofocusPictures: autofocusPictures && post.imageUrls.isEmpty,
              contentCardBuilder: contentCardBuilder,
              inDetail: inDetail,
              layoutOnly: layoutOnly,
              expansionState: expansionState,
              onOpenUser: onOpenUser,
              onOpenVideo: onOpenVideo,
              onOpenLink: onOpenLink,
              depth: depth + 1,
            ),
          ),
        ],
        if (depth == 0) ...[SizedBox(height: tv ? 6 : 16), ?actions],
      ],
    );
  }
}

class _VideoPreview extends StatelessWidget {
  const _VideoPreview({
    required this.video,
    required this.tv,
    required this.layoutOnly,
  });

  final VideoSummary video;
  final bool tv, layoutOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final counts =
        '${compactCount(video.playCount)}播放 · ${compactCount(video.danmakuCount)}弹幕';
    const overlay = TextStyle(color: Colors.white, fontSize: 12);
    final cover = Stack(
      fit: StackFit.expand,
      children: [
        _image(
          Uri.tryParse(video.coverUrl),
          layoutOnly: layoutOnly,
          fit: BoxFit.cover,
          decodeWidth: tv ? 520 : 960,
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black87],
              ),
            ),
            child: Wrap(
              alignment: tv ? WrapAlignment.end : WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                if (!tv) Text(counts, style: overlay),
                Text(durationLabel(video.duration), style: overlay),
              ],
            ),
          ),
        ),
      ],
    );
    final title = Text(
      video.title,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: tv ? theme.textTheme.titleMedium : theme.textTheme.titleSmall,
    );
    return DynamicMediaLayout(
      inline: tv,
      cover: cover,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: tv
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  const SizedBox(height: 8),
                  Text(
                    counts,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              )
            : title,
      ),
    );
  }
}

class _DynamicActions extends StatelessWidget {
  const _DynamicActions({
    required this.post,
    required this.liked,
    required this.likeCount,
    required this.repostCount,
    required this.busy,
    this.onShare,
    this.onComment,
    this.onLike,
  });
  final DynamicPost post;
  final bool liked, busy;
  final int? likeCount, repostCount;
  final VoidCallback? onShare, onComment, onLike;

  @override
  Widget build(BuildContext context) {
    Widget action(
      InteractionGlyph glyph,
      String label,
      int? count,
      VoidCallback? callback, {
      bool selected = false,
    }) => Tooltip(
      message: label,
      child: Semantics(
        label: '$label ${compactCount(count)}',
        button: callback != null,
        selected: selected,
        child: InkWell(
          onTap: busy ? null : callback,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InteractionIcon(
                  glyph,
                  key: ValueKey(post.id),
                  size: 18,
                  selected: selected,
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                const SizedBox(width: 6),
                Text(
                  count == null ? label : compactCount(count),
                  style: selected
                      ? TextStyle(color: Theme.of(context).colorScheme.primary)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        action(InteractionGlyph.share, '分享动态', repostCount, onShare),
        action(
          InteractionGlyph.comment,
          post.commentForbidden ? '评论已关闭' : '查看评论',
          post.commentCount,
          onComment,
        ),
        action(
          InteractionGlyph.like,
          liked ? '取消点赞动态' : '点赞动态',
          likeCount,
          onLike,
          selected: liked,
        ),
      ],
    );
  }
}

Widget _image(
  Uri? url, {
  BoxFit fit = BoxFit.contain,
  int decodeWidth = 256,
  bool layoutOnly = false,
  bool opensViewer = false,
}) {
  if (layoutOnly) return const SizedBox.expand();
  if (url == null || !['http', 'https'].contains(url.scheme)) {
    return const Icon(Icons.image_outlined);
  }
  return AppNetworkImage(
    url: publicImageThumbnail(url, width: decodeWidth).toString(),
    viewerOriginal: opensViewer ? url : null,
    cacheWidth: decodeWidth,
    fit: fit,
    errorBuilder: (_, _, _) =>
        const Center(child: Icon(Icons.image_not_supported_outlined)),
  );
}

double _pictureAspectRatio(DynamicPost post, Uri image) {
  final ratio = post.imageAspectRatios[image];
  return ratio != null && ratio.isFinite && ratio > 0 ? ratio : 1;
}

Widget _picture(
  BuildContext context,
  Uri url, {
  required List<Uri> images,
  required int imageIndex,
  bool autofocus = false,
  BoxFit fit = BoxFit.contain,
  int decodeWidth = 256,
  bool layoutOnly = false,
}) => Semantics(
  label: '查看动态图片',
  button: true,
  child: InkWell(
    autofocus: autofocus,
    onTap: () => showImageViewer(context, images, imageIndex),
    child: _image(
      url,
      fit: fit,
      decodeWidth: decodeWidth,
      layoutOnly: layoutOnly,
      opensViewer: true,
    ),
  ),
);
