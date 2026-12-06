import 'dart:async';

import 'package:flutter/services.dart';

bool isDolbyDigitalPlus(String? codec) => const {
  'ec-3',
  'ec+3',
  'eac3',
  'audio/eac3',
  'audio/eac3-joc',
}.contains(codec?.toLowerCase());

bool isAtmosProfile(String? profile) =>
    profile?.toLowerCase().contains('dolby atmos') == true ||
    profile?.toLowerCase() == 'audio/eac3-joc';

/// Selects encoded output only on an endpoint that accepts the DD+ carrier.
final class DesktopDolbyOutput {
  DesktopDolbyOutput({
    required this.write,
    required this.isCurrent,
    required this.rate,
    required this.volume,
    required this.gain,
    this.probe,
  });
  static const _channel = MethodChannel('bilisail/audio_passthrough');
  final void Function(String, String) write;
  final bool Function() isCurrent;
  final Future<bool?> Function()? probe;
  double rate, volume, gain;
  bool _accepts = false, _enabled = false, _checking = false, _stopped = false;
  Timer? _routes;

  Future<void> start() async {
    await _refresh();
    if (!_stopped && isCurrent()) {
      _routes = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
    }
  }

  Future<void> _refresh() async {
    if (_checking || _stopped || !isCurrent()) return;
    _checking = true;
    try {
      try {
        final accepts =
            await (probe?.call() ?? _channel.invokeMethod<bool>('acceptsEac3'))
                .timeout(const Duration(seconds: 1));
        // A new Pulse stream needs one mainloop turn to identify its sink.
        // Preserve the transport while that same route is being queried.
        if (accepts == null && probe != null) return;
        _accepts = accepts == true;
      } on StateError {
        return;
      } on MissingPluginException {
        _accepts = false;
      } on PlatformException {
        _accepts = false;
      } on TimeoutException {
        _accepts = false;
      }
      // The native player may start closing during the route query. A failed
      // refresh leaves the last successful state available for the next poll.
      try {
        apply();
      } on StateError {
        return;
      }
    } finally {
      _checking = false;
    }
  }

  void apply() {
    final enable = _accepts && rate == 1 && volume == 100 && gain == 0;
    if (_stopped || !isCurrent() || _enabled == enable) return;
    write('audio-spdif', enable ? 'eac3' : '');
    _enabled = enable;
  }

  void stop() {
    _stopped = true;
    _routes?.cancel();
    _routes = null;
    _enabled = false;
  }
}

/// Apple renders compressed samples at ordinary player volume. Tempo and
/// user gain use mpv's PCM path and return to JOC at neutral settings.
final class AppleJocOutput {
  AppleJocOutput({required this.rate, required this.gain, required this.write})
    : _enabled = rate == 1 && gain == 0;

  final void Function(String) write;
  double rate, gain;
  bool _enabled;
  String get option => _enabled ? 'apple-joc' : '';

  void apply() {
    final enable = rate == 1 && gain == 0;
    if (_enabled == enable) return;
    write(enable ? 'apple-joc' : '');
    _enabled = enable;
  }
}
