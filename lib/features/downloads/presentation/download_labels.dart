import '../../../domain/video_codec.dart';
import '../domain/download_models.dart';

String downloadByteText(int bytes) {
  if (bytes < 1024) return '$bytes B';
  var value = bytes.toDouble();
  for (final unit in ['KB', 'MB', 'GB', 'TB']) {
    value /= 1024;
    if (value < 1024 || unit == 'TB') {
      return '${value.toStringAsFixed(value < 10 ? 1 : 0)} $unit';
    }
  }
  return '$bytes B';
}

String downloadQualityText(int quality) => switch (quality) {
  127 => '8K',
  126 => '杜比视界',
  125 => 'HDR',
  120 => '4K',
  116 => '1080P 60帧',
  112 => '1080P+',
  80 => '1080P',
  74 => '720P 60帧',
  64 => '720P',
  32 => '480P',
  16 => '360P',
  _ => '画质 $quality',
};

String downloadCodecText(VideoCodecPreference codec) => switch (codec) {
  VideoCodecPreference.h264 => 'H.264',
  VideoCodecPreference.hevc => 'HEVC',
  VideoCodecPreference.av1 => 'AV1',
  VideoCodecPreference.dolbyVision => '杜比视界',
};

String downloadFormatText(DownloadTask task) => [
  downloadQualityText(task.selection.quality),
  downloadCodecText(task.selection.codec),
  if (task.audioQuality case final audioQuality?) audioQuality.displayLabel,
  task.selection.output.label,
].join(' · ');

String downloadPartLabel(DownloadItem item) {
  final label = 'P${item.part.page}';
  final title = item.part.title.trim();
  return title.isEmpty || title == label ? label : '$label · $title';
}
