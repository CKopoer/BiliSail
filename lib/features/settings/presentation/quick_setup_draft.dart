import 'package:flutter/foundation.dart';

import '../domain/app_settings.dart';

enum QuickSetupStep {
  appearance('外观', '外观布局', '外观与显示、导航与布局'),
  home('首页', '首页推荐', '推荐与过滤'),
  playback('播放', '播放习惯', '播放与进度、播放界面与手势'),
  playbackLayout('布局', '播放页布局', '播放界面与手势'),
  quality('画质', '画质声音', '画质与声音、网络与缓存'),
  danmaku('弹幕', '弹幕字幕', '弹幕与字幕'),
  skip('片段', '片段跳过', '空降助手、播放与进度');

  const QuickSetupStep(this.shortLabel, this.title, this.categories);
  final String shortLabel, title, categories;
}

typedef _Edit = ({
  String before,
  String after,
  AppSettings Function(AppSettings) apply,
});

/// Each row owns just its own lens into the snapshot. Replaying the edits on
/// the latest committed settings keeps changes from other windows intact.
final class QuickSetupDraft {
  QuickSetupDraft(this.original);
  final AppSettings original;
  late AppSettings value = original;
  final _edits = <(QuickSetupStep, String), _Edit>{};

  int get count => _edits.length;
  Iterable<String> changes(QuickSetupStep step) sync* {
    for (final entry in _edits.entries) {
      if (entry.key.$1 == step) {
        yield '${entry.key.$2}　${entry.value.before} → ${entry.value.after}';
      }
    }
  }

  AppSettings applyTo(AppSettings current) {
    for (final edit in _edits.values) {
      current = edit.apply(current);
    }
    return current;
  }

  void set<T>(
    QuickSetupStep step,
    String title,
    T Function(AppSettings) read,
    T next,
    AppSettings Function(AppSettings, T) write,
    String Function(T) format,
  ) {
    final initial = read(original);
    final key = (step, title);
    if (initial == next ||
        (initial is List<Object?> &&
            next is List<Object?> &&
            listEquals(initial, next))) {
      _edits.remove(key);
      // Undo also restores implicit defaults, e.g. Android's TV font scale.
      value = applyTo(original);
    } else {
      AppSettings apply(AppSettings s) => write(s, next);
      _edits[key] = (
        before: format(initial),
        after: format(next),
        apply: apply,
      );
      value = apply(value);
    }
  }
}
