import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/playback_network.dart';

/// One subscription for the process, shared by foreground and standby players.
final class MobilePlaybackNetwork extends ValueNotifier<PlaybackNetwork> {
  MobilePlaybackNetwork() : super(PlaybackNetwork.unknown) {
    _subscription = const EventChannel('dev.bilisail/playback_network')
        .receiveBroadcastStream()
        .listen((event) {
          value =
              PlaybackNetwork.values
                  .where((item) => item.name == event)
                  .firstOrNull ??
              PlaybackNetwork.unknown;
        }, onError: (Object _) => value = PlaybackNetwork.unknown);
  }

  late final StreamSubscription<Object?> _subscription;

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}
