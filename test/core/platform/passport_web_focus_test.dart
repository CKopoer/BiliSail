import 'dart:async';

import 'package:bilisail/core/platform/passport_web_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';
import 'package:webview_all_android/webview_all_android.dart';

void main() {
  const channel = MethodChannel('bilisail/passport_web_focus');

  testWidgets(
    'only explicit confirmation passes the current native view ID, with safe retry',
    (tester) async {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (calls.length == 1) {
          throw PlatformException(code: 'private-native-error');
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(
                  autofocus: true,
                  onPressed: () {},
                  child: const Text('返回'),
                ),
                PassportWebFocus(
                  controller: WebViewController.fromPlatform(_Controller()),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);
      expect(find.textContaining('private-native-error'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls.map((call) => call.method), ['focus', 'focus']);
      expect(calls.map((call) => call.arguments), [37, 37]);
      expect(find.text('进入网页'), findsOneWidget);
    },
  );

  testWidgets('a late focus response cannot alter a dismissed dialog', (
    tester,
  ) async {
    final response = Completer<bool>();
    var requests = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) {
      requests++;
      return response.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PassportWebFocus(
            controller: WebViewController.fromPlatform(_Controller()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(requests, 1);
    await tester.pumpWidget(const SizedBox());
    response.complete(false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _Controller extends Fake implements AndroidWebViewController {
  @override
  int get webViewIdentifier => 37;
}
