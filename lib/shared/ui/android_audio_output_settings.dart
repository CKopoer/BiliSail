import 'package:bili_player/android_audio_output.dart';
import 'package:material_ui/material_ui.dart';

extension AndroidAudioOutputDescriptions on AndroidAudioOutput {
  String get driverHint => switch (driver) {
    AndroidAudioDriver.auto => '依次尝试 AAudio、OpenSL ES、AudioTrack。',
    AndroidAudioDriver.opensles => '固定使用 OpenSL ES 输出。',
    AndroidAudioDriver.aaudio => '固定使用 Android 原生 AAudio 输出。',
    AndroidAudioDriver.audiotrack => '固定使用系统 AudioTrack 输出。',
  };

  String get modeHint => switch (mode) {
    AndroidAudioPerformanceMode.none => '由系统决定普通音频输出的延迟和功耗。',
    AndroidAudioPerformanceMode.lowLatency => '优先降低音频延迟，部分设备可能限制系统音效。',
    AndroidAudioPerformanceMode.powerSaving => '优先降低功耗，音频延迟可能增加。',
  };
}

class AndroidAudioOutputSettings extends StatelessWidget {
  const AndroidAudioOutputSettings({
    super.key,
    required this.value,
    required this.onDriver,
    required this.onMode,
  });

  final AndroidAudioOutput value;
  final ValueChanged<AndroidAudioDriver> onDriver;
  final ValueChanged<AndroidAudioPerformanceMode> onMode;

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
        '音频性能模式',
        value.mode,
        AndroidAudioPerformanceMode.values,
        (m) => m.label,
        value.modeHint,
        onMode,
      ),
    ],
  );

  Widget _choice<T>(
    String title,
    T value,
    List<T> values,
    String Function(T) label,
    String hint,
    ValueChanged<T> change,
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
          onChanged: (item) {
            if (item != null) change(item);
          },
        ),
        Text(hint),
      ],
    ),
  );
}
