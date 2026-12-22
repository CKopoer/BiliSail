enum ApiAppFeedbackKind { dislike, feedback }

final class ApiAppFeedbackReason {
  const ApiAppFeedbackReason({
    required this.id,
    required this.name,
    required this.kind,
    this.mid,
    this.rid,
    this.tagId,
    this.toast,
  });
  final String id, name;
  final ApiAppFeedbackKind kind;
  final String? mid, rid, tagId, toast;

  bool get targetsUploader => kind == ApiAppFeedbackKind.dislike && id == '4';

  /// Story groups and detail reasons use different shapes. Two channels can
  /// share reason 3, and a content feedback ID can overlap a dislike ID.
  static List<ApiAppFeedbackReason> forVideo(Map<String, Object?> data) {
    String? id(Object? value) {
      final text = value is int || value is String ? '$value' : '';
      return RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(text) ? text : null;
    }

    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty && value.length <= 128
        ? value.trim()
        : null;
    final result = <ApiAppFeedbackReason>[];
    void add(Object? entries, ApiAppFeedbackKind kind) {
      if (entries is! List<Object?>) return;
      for (final entry in entries.take(20).whereType<Map<String, Object?>>()) {
        final reason = id(entry['id']);
        final title = text(entry['title']) ?? text(entry['name']);
        final subtitle = text(entry['sub_title']);
        final mid = id(entry['upper_mid'] ?? entry['mid']);
        final tag = id(entry['tag_id']);
        if (reason == null ||
            title == null ||
            (entry['action_type'] != null && entry['action_type'] != 1) ||
            kind == ApiAppFeedbackKind.dislike &&
                (reason == '3' && tag == null ||
                    reason == '4' && mid == null)) {
          continue;
        }
        result.add(
          ApiAppFeedbackReason(
            id: reason,
            name: subtitle == null ? title : '$title $subtitle',
            kind: kind,
            mid: mid,
            rid: id(entry['rid']),
            tagId: tag,
            toast: text(entry['toast']),
          ),
        );
      }
    }

    final v3 = data['dislike_reasons_v3'];
    if (v3 case {'dislike': {'items': final items}}) {
      add(items, ApiAppFeedbackKind.dislike);
    }
    if (data['dislike_reasons_v2'] case {
      'reasons': final reasons,
    } when result.isEmpty) {
      add(reasons, ApiAppFeedbackKind.dislike);
    }
    if (v3 case {'feedback': {'items': final items}}) {
      add(items, ApiAppFeedbackKind.feedback);
    }
    return List.unmodifiable(result);
  }
}
