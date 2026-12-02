/// Android PCM output selection. mpv tries the Auto list in order.
enum AndroidAudioDriver {
  auto('Auto', 'aaudio,opensles,audiotrack'),
  aaudio('AAudio', 'aaudio'),
  opensles('OpenSL ES', 'opensles'),
  audiotrack('AudioTrack', 'audiotrack');

  const AndroidAudioDriver(this.label, this.mpvValue);
  final String label;
  final String mpvValue;

  bool allows(AndroidAudioDriver driver) => this == auto || this == driver;
}

enum AndroidAudioPerformanceMode {
  none('系统默认', 'none'),
  lowLatency('低延迟', 'low-latency'),
  powerSaving('省电', 'power-saving');

  const AndroidAudioPerformanceMode(this.label, this.mpvValue);
  final String label;
  final String mpvValue;
}

enum OpenSlPerformanceMode {
  latency('LATENCY'),
  none('NONE'),
  latencyEffects('LATENCY_EFFECTS'),
  powerSaving('POWER_SAVING');

  const OpenSlPerformanceMode(this.label);
  final String label;
}

typedef AndroidAudioOutput = ({
  AndroidAudioDriver driver,
  OpenSlPerformanceMode mode,
  AndroidAudioPerformanceMode aaudioMode,
  AndroidAudioPerformanceMode audioTrackMode,
});

const defaultAndroidAudioOutput = (
  driver: AndroidAudioDriver.auto,
  mode: OpenSlPerformanceMode.latency,
  aaudioMode: AndroidAudioPerformanceMode.none,
  audioTrackMode: AndroidAudioPerformanceMode.none,
);

extension AndroidAudioOutputCopy on AndroidAudioOutput {
  AndroidAudioOutput copyWith({
    AndroidAudioDriver? driver,
    OpenSlPerformanceMode? mode,
    AndroidAudioPerformanceMode? aaudioMode,
    AndroidAudioPerformanceMode? audioTrackMode,
  }) => (
    driver: driver ?? this.driver,
    mode: mode ?? this.mode,
    aaudioMode: aaudioMode ?? this.aaudioMode,
    audioTrackMode: audioTrackMode ?? this.audioTrackMode,
  );
}
