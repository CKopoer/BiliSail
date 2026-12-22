import 'package:material_ui/material_ui.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/recommendation_source.dart';
import '../../../domain/video.dart';

class VideoFeedbackDialog extends StatefulWidget {
  const VideoFeedbackDialog({
    super.key,
    required this.author,
    required this.load,
  });

  final String author;
  final Future<RecommendationFeedback> Function() load;

  @override
  State<VideoFeedbackDialog> createState() => _VideoFeedbackDialogState();
}

class _VideoFeedbackDialogState extends State<VideoFeedbackDialog> {
  late final _options = widget.load();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('不感兴趣'),
    scrollable: true,
    content: FutureBuilder(
      future: _options,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        final feedback = snapshot.data;
        if (feedback == null) {
          return Text(switch (snapshot.error) {
            AppFailure(:final message) => message,
            _ => '反馈原因加载失败，请稍后重试',
          });
        }
        Widget option(String label, RecommendationFeedback value) =>
            SimpleDialogOption(
              onPressed: () {
                if (ModalRoute.isCurrentOf(context) == true) {
                  Navigator.pop(context, value);
                }
              },
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
              child: Text(label),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (feedback.source != RecommendationSource.app) ...[
              option('我不想看该视频', feedback),
              if (feedback.selectUploader() case final uploader?)
                option('不看 UP 主 ${widget.author}', uploader),
            ] else if (feedback.reasons.isEmpty)
              const Text('此视频暂未提供可用的反馈原因')
            else
              for (final kind in RecommendationFeedbackReasonKind.values)
                if (feedback.reasons.any((reason) => reason.kind == kind)) ...[
                  if (kind == RecommendationFeedbackReasonKind.feedback) ...[
                    const Divider(),
                    Text(
                      '内容反馈',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                  for (final reason in feedback.reasons)
                    if (reason.kind == kind)
                      option(reason.name, feedback.selectReason(reason)),
                ],
          ],
        );
      },
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}
