import 'package:bili_player/android_audio_output.dart';
import 'package:material_ui/material_ui.dart';

extension AndroidAudioOutputDescriptions on AndroidAudioOutput {
  String get driverHint => switch (driver) {
    AndroidAudioDriver.auto => '依次尝试 AAudio、OpenSL ES、AudioTrack。',
    AndroidAudioDriver.opensles => '固定使用 OpenSL ES，可调整下方性能模式。',
    AndroidAudioDriver.aaudio => '固定使用 Android 原生 AAudio 输出。',
    AndroidAudioDriver.audiotrack => '固定使用系统 AudioTrack 输出。',
  };

  String get modeHint => driver.allows(AndroidAudioDriver.opensles)
      ? switch (mode) {
          OpenSlPerformanceMode.latency => '优先低延迟，系统音效可能受限。',
          OpenSlPerformanceMode.none => '允许设备音效，外放低频偏少时可尝试。',
          OpenSlPerformanceMode.latencyEffects => '兼顾低延迟和系统音效，取决于设备支持。',
          OpenSlPerformanceMode.powerSaving => '优先省电，允许系统音效。',
        }
      : '仅在实际使用 OpenSL ES 时生效。';

  String get aaudioModeHint => driver.allows(AndroidAudioDriver.aaudio)
      ? '向系统请求 AAudio 性能模式，实际效果取决于设备和输出。'
      : '仅在实际使用 AAudio 时生效。';

  String get audioTrackModeHint => driver.allows(AndroidAudioDriver.audiotrack)
      ? 'Android 8.0 起可为普通音频请求 AudioTrack 性能模式。'
      : '仅在实际使用 AudioTrack 时生效。';
}

class AndroidAudioOutputSettings extends StatelessWidget {
  const AndroidAudioOutputSettings({
    super.key,
    required this.value,
    required this.onDriver,
    required this.onMode,
    required this.onAAudioMode,
    required this.onAudioTrackMode,
  });

  final AndroidAudioOutput value;
  final ValueChanged<AndroidAudioDriver> onDriver;
  final ValueChanged<OpenSlPerformanceMode> onMode;
  final ValueChanged<AndroidAudioPerformanceMode> onAAudioMode,
      onAudioTrackMode;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _choice(
        '音频输出',
        value.driver,
        AndroidAudioDriver.values,
        (d) => d.label,
        value.driverHint,
        onDriver,
      ),
      _choice(
        'AAudio 性能模式',
        value.aaudioMode,
        AndroidAudioPerformanceMode.values,
        (mode) => mode.label,
        value.aaudioModeHint,
        value.driver.allows(AndroidAudioDriver.aaudio) ? onAAudioMode : null,
      ),
      _choice(
        'OpenSL ES 性能模式',
        value.mode,
        OpenSlPerformanceMode.values,
        (m) => m.label,
        value.modeHint,
        value.driver.allows(AndroidAudioDriver.opensles) ? onMode : null,
      ),
      _choice(
        'AudioTrack 性能模式',
        value.audioTrackMode,
        AndroidAudioPerformanceMode.values,
        (mode) => mode.label,
        value.audioTrackModeHint,
        value.driver.allows(AndroidAudioDriver.audiotrack)
            ? onAudioTrackMode
            : null,
      ),
    ],
  );

  Widget _choice<T>(
    String title,
    T value,
    List<T> values,
    String Function(T) label,
    String hint,
    ValueChanged<T>? change,
  ) => ListTile(
    title: Text(title),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButton<T>(
          isExpanded: true,
          value: value,
          items: [
            for (final item in values)
              DropdownMenuItem(value: item, child: Text(label(item))),
          ],
          onChanged: change == null
              ? null
              : (item) {
                  if (item != null) change(item);
                },
        ),
        Text(hint),
      ],
    ),
  );
}
