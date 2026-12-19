import 'dart:async';

import '../android_audio_output.dart';
import 'native_readiness.dart';
import 'validated_source.dart';

const _lavfTimeout = 'rw_timeout=5000000';

/// File-local options replace the global lavf list until mpv unloads the
/// entry. Keep the TLS timeout and let lavf build each Range, including seeks.
Map<String, String> nativeHttpOptions(ValidatedSource plan) {
  final ranges = plan.vodHttpRanges;
  if (ranges == null) return const {};
  return {
    // Some lavf versions default to closing the connection after each range.
    'stream-lavf-o':
        '$_lavfTimeout,multiple_requests=1,initial_request_size=${ranges.initialBytes},'
        'request_size=${ranges.requestBytes}',
  };
}

/// Keep the decoder and DASH pair alive without opening a physical output.
/// mpv's timed null driver still supplies the audio clock and decoded params.
final class MobileAudioRoute {
  String? _savedDriver;
  bool get silent => _savedDriver != null;

  void update({
    required bool muted,
    required String Function(String) read,
    required void Function(String, String) write,
  }) {
    if (muted == silent) return;
    if (muted) {
      final driver = read('ao');
      write('ao', 'null');
      _savedDriver = driver;
    } else {
      write('ao', _savedDriver!);
      _savedDriver = null;
    }
  }
}

/// The ao option itself reloads mpv's output. A mode-only change needs an
/// explicit reload only when the active output's mode changes.
Future<void> applyAndroidAudioOutput(
  AndroidAudioOutput output, {
  required String Function(String) read,
  required void Function(String, String) write,
  required Future<void> Function() reload,
}) async {
  final activeDriver = read('current-ao');
  final modes = {
    'aaudio': output.mode.mpvValue,
    'opensles': output.mode.openSlMode.label,
    'audiotrack': output.mode.mpvValue,
  };
  var activeModeChanged = false;
  for (final entry in modes.entries) {
    final property = '${entry.key}-performance-mode';
    final current = read(property);
    if (current.isEmpty || current == entry.value) continue;
    write(property, entry.value);
    activeModeChanged |= activeDriver == entry.key;
  }
  if (read('ao') != output.driver.mpvValue) {
    write('ao', output.driver.mpvValue);
  } else if (activeModeChanged) {
    await reload();
  }
}

/// Native playback defaults, independent of source and playback rate.
/// Pitch correction, audio buffering and decoder queues remain owned by mpv.
Future<void> configureNativePlaybackPolicy({
  required bool isAndroid,
  required bool isMacOS,
  required Future<void> Function(String, String) write,
  required Future<String> Function(String) read,
  required bool Function() isCurrent,
  required Duration timeout,
  int? experimentalAutosync,
}) async {
  final watch = Stopwatch()..start();
  Duration remaining() {
    if (!isCurrent()) throw const SourceSuperseded();
    final value = timeout - watch.elapsed;
    if (value <= Duration.zero) {
      throw TimeoutException('Native playback configuration timed out.');
    }
    return value;
  }

  // Older SDKs, including PiliPlus's Windows build, use lavf already. Newer
  // libmpv builds enable curl, whose retry budget spans an unbounded response.
  // Use the same lavf reconnect path on builds that expose this capability.
  final capabilityTimeout = remaining();
  final transport = await read('curl-enabled').timeout(capabilityTimeout);
  remaining();
  final properties = {
    if (transport == 'yes' || transport == 'no') 'curl-enabled': 'no',
    // network-timeout bounds TCP waits, but not lavf's outer TLS EAGAIN loop.
    // SChannel can keep returning EAGAIN for an incomplete record after TCP
    // EOF. Bound that loop too, so lavf can reconnect from the received offset
    // instead of leaving an empty demuxer cache paused indefinitely.
    'stream-lavf-o': _lavfTimeout,
    'video-sync': 'display-resample',
    'autosync': '${experimentalAutosync ?? (isAndroid ? 30 : 0)}',
    if (isAndroid) 'ao': defaultAndroidAudioOutput.driver.mpvValue,
    // CoreAudio can reject 48 kHz planar float when setting the channel layout.
    // mpv applies this option only to decoded PCM, including fallback from JOC.
    if (isMacOS) 'audio-format': 'float',
    // The official SDK overrides these; PiliPlus leaves mpv's defaults intact.
    'hr-seek': 'default',
    'hr-seek-framedrop': 'yes',
    'cache-on-disk': 'no',
  };
  for (final entry in properties.entries) {
    final writeTimeout = remaining();
    await write(entry.key, entry.value).timeout(writeTimeout);
    final readTimeout = remaining();
    final applied = await read(entry.key).timeout(readTimeout);
    remaining();
    if (applied != entry.value) {
      throw StateError('The native backend rejected playback configuration.');
    }
  }
}
