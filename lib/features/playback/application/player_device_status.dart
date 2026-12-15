import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/player_battery.dart';

final playerClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);
final playerBatteryReaderProvider = Provider<Future<PlayerBattery?> Function()>(
  (ref) =>
      () async => null,
);

final playerBatteryProvider = FutureProvider.autoDispose<PlayerBattery?>((ref) {
  // Keep a single sample across short toolbar fades. An unobserved
  // provider expires without starting another platform read.
  final cached = ref.keepAlive();
  final refresh = Timer(const Duration(seconds: 30), () {
    cached.close();
    ref.invalidateSelf();
  });
  ref.onDispose(refresh.cancel);
  return ref.watch(playerBatteryReaderProvider)();
});
