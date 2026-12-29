import 'dart:async';

import 'package:bilisail/core/platform/android_startup.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<Object?> recordSystemUiModes(TestWidgetsFlutterBinding binding) {
    final messages = <Object?>[];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
          messages.add(call.arguments);
        }
        return null;
      },
    );
    return messages;
  }

  testWidgets('headless engine applies edge to edge only on first resume', (
    tester,
  ) async {
    final binding = tester.binding;
    final messages = recordSystemUiModes(binding);
    tester.view.physicalSize = Size.zero;
    addTearDown(tester.view.resetPhysicalSize);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    var attached = false;
    unawaited(
      prepareAndroidStartup(binding, null).then((_) => attached = true),
    );
    await tester.pump();
    expect(attached, isFalse);
    expect(messages, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(attached, isTrue);
    expect(messages, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(messages, ['SystemUiMode.edgeToEdge']);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(messages, hasLength(1));
  });

  testWidgets('window metrics suffice even before lifecycle delivery', (
    tester,
  ) async {
    final binding = tester.binding;
    final messages = recordSystemUiModes(binding);
    tester.view.physicalSize = Size.zero;
    addTearDown(tester.view.resetPhysicalSize);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
    var attached = false;
    unawaited(
      prepareAndroidStartup(binding, null).then((_) => attached = true),
    );
    await tester.pump();
    expect(attached, isFalse);
    tester.view.physicalSize = const Size(720, 1280);
    await tester.pump();
    expect(attached, isTrue);
    expect(messages, isEmpty);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(messages, ['SystemUiMode.edgeToEdge']);
  });

  testWidgets(
    'unanswered and failed platform calls do not hold the first frame',
    (tester) async {
      final binding = tester.binding;
      final pending = Completer<void>();
      var calls = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method != 'SystemChrome.setEnabledSystemUIMode') return;
          if (++calls == 1) return pending.future;
          throw PlatformException(code: 'unavailable');
        },
      );
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await prepareAndroidStartup(binding, null);
      await tester.pumpWidget(const SizedBox());
      expect(calls, 1);
      expect(binding.sendFramesToEngine, isTrue);
      await tester.pump(const Duration(seconds: 3));
      pending.complete();
      await prepareAndroidStartup(binding, null);
      await tester.pump();
      expect(calls, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
