import '../../../domain/user.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/video.dart';
import '../../../shared/ui/network_avatar.dart';
import '../../../shared/ui/video_card.dart';
import '../../../shared/ui/user_follow_button.dart';
import '../../../shared/ui/workspace_link.dart';
import '../application/video_author_controller.dart';
import '../domain/video_author_repository.dart';
import 'video_staff_panel.dart';

final class VideoAuthorHeader extends ConsumerWidget {
  const VideoAuthorHeader({
    super.key,
    required this.video,
    this.compact = false,
    this.sidebar = false,
    this.onLogin,
    this.onOpenUser,
  });
  static const compactInlineWidth = 280.0;

  final VideoDetail video;
  final bool compact;
  final bool sidebar;
  final VoidCallback? onLogin;
  final ValueChanged<UserId>? onOpenUser;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (video.staff.isNotEmpty) {
      return VideoStaffPanel(
        key: ValueKey(video.summary.id),
        members: video.staff,
        onLogin: onLogin,
        onOpenUser: onOpenUser,
      );
    }
    final mid = video.authorMid;
    final provider = mid == null
        ? null
        : videoAuthorControllerProvider(VideoAuthorId(mid));
    final state = provider == null ? null : ref.watch(provider);
    final author = state?.author;
    final theme = Theme.of(context);
    final button = state == null || state.isSelf || mid == null
        ? null
        : UserFollowButton(
            id: UserId(mid),
            onLogin: onLogin,
            compact: true,
            showMessage: false,
          );
    final userId = UserId.tryParse(video.authorMid) ?? video.summary.authorId;
    final openAuthor = userId?.isValid == true && onOpenUser != null
        ? () => onOpenUser!(userId!)
        : null;
    final statistics = Text(
      '${compactCount(author?.followerCount)}粉丝 · '
      '${compactCount(author?.likeCount)}获赞',
      style: theme.textTheme.bodySmall,
    );
    final identityFit = sidebar ? FlexFit.loose : FlexFit.tight;
    final identity = InkWell(
      onTap: openAuthor,
      onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, openAuthor),
      child: Row(
        mainAxisSize: sidebar ? MainAxisSize.min : MainAxisSize.max,
        children: [
          NetworkAvatar(
            url: video.summary.authorAvatarUrl,
            name: video.summary.author,
            radius: 21,
          ),
          const SizedBox(width: 10),
          Flexible(
            fit: identityFit,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.summary.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(height: 16 / 14),
                ),
                const SizedBox(height: 3),
                if (compact)
                  FittedBox(fit: BoxFit.scaleDown, child: statistics)
                else
                  statistics,
              ],
            ),
          ),
        ],
      ),
    );
    final leadingIdentity = sidebar
        ? Align(alignment: AlignmentDirectional.centerStart, child: identity)
        : identity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            // Large text keeps the statistics legible without squeezing the button.
            if (button == null) return leadingIdentity;
            if ((!sidebar &&
                    constraints.maxWidth <
                        (compact ? compactInlineWidth : 300)) ||
                MediaQuery.textScalerOf(context).scale(14) > 20) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  leadingIdentity,
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: button),
                ],
              );
            }
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(fit: identityFit, child: identity),
                const SizedBox(width: 8),
                button,
              ],
            );
          },
        ),
        if (state?.message case final String message)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(message, style: theme.textTheme.bodySmall),
                ),
                if (state != null && !state.signedIn && provider != null)
                  IconButton(
                    tooltip: '刷新 UP 主信息',
                    onPressed: state.loading
                        ? null
                        : () => ref.read(provider.notifier).refresh(),
                    icon: const Icon(Icons.refresh, size: 18),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
