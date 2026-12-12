import 'dart:async';

import 'package:bilisail/core/platform/android_device.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.bilisail.bilisail/device');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const profile = {
    'leanback': false,
    'television': true,
    'touchscreen': false,
    'lowRam': true,
    'api': 28,
    'abis': ['armeabi-v7a'],
  };
  final changed = {
    ...profile,
    'television': false,
    'touchscreen': true,
    'abis': ['arm64-v8a', 'armeabi-v7a'],
  };
  late AndroidDevice device;

  Future<void> notify(Object? payload) async {
    final response = await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('capabilitiesChanged', payload),
      ),
      null,
    );
    if (response != null) channel.codec.decodeEnvelope(response);
  }

  setUp(() => device = AndroidDevice());
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    device.dispose();
  });

  test('reads public capabilities and reports only genuine changes', () async {
    var updates = 0;
    device.addListener(() => updates++);
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'capabilities');
      expect(call.arguments, isNull);
      return profile;
    });
    await device.initialize();
    final value = device.value!;
    expect(value.leanback, isFalse);
    expect(value.television, isTrue);
    expect(value.touchscreen, isFalse);
    expect(value.lowRam, isTrue);
    expect(value.api, 28);
    expect(value.abis, ['armeabi-v7a']);
    expect(() => value.abis.clear(), throwsUnsupportedError);
    await notify(profile);
    await notify({...profile, 'api': 0});
    expect(updates, 1);
    await notify(changed);
    await notify(changed);
    expect(updates, 2);
    expect(device.value?.abis, ['arm64-v8a', 'armeabi-v7a']);
    expect(device.value?.touchscreen, isTrue);
    expect(device.value?.television, isFalse);
  });

  test(
    'missing plugin, platform errors and partial profiles stay unknown',
    () async {
      await device.initialize();
      expect(device.value, isNull);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'unavailable'),
      );
      await device.initialize();
      expect(device.value, isNull);
      for (final invalid in [
        null,
        {'touchscreen': false},
        {...profile, 'lowRam': 'true'},
        {...profile, 'api': -1},
        {...profile, 'abis': []},
        {
          ...profile,
          'abis': [''],
        },
        {
          ...profile,
          'abis': ['arm64-v8a', 7],
        },
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => invalid);
        await device.initialize();
        expect(device.value, isNull, reason: '$invalid');
      }
    },
  );

  testWidgets('timeout discards a late reply and keeps change notifications', (
    tester,
  ) async {
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (_) => pending.future);
    var ready = false;
    final startup = device.initialize().then((_) => ready = true);
    await tester.pump(const Duration(milliseconds: 999));
    expect(ready, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(ready, isTrue);
    await startup;
    pending.complete(profile);
    await tester.pump();
    expect(device.value, isNull);
    await notify(changed);
    expect(device.value?.touchscreen, isTrue);
  });

  test('a configuration event wins over the pending initial read', () async {
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (_) => pending.future);
    final startup = device.initialize();
    await notify(changed);
    pending.complete(profile);
    await startup;
    expect(device.value?.television, isFalse);
    expect(device.value?.abis, ['arm64-v8a', 'armeabi-v7a']);
  });

  test(
    'disposing detaches the callback and ignores the initial response',
    () async {
      final pending = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (_) => pending.future);
      final old = AndroidDevice();
      final startup = old.initialize();
      old.dispose();
      await notify(changed);
      pending.complete(profile);
      await startup;
      expect(old.value, isNull);
    },
  );
}
