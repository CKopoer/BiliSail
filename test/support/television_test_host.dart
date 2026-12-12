import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/shared/ui/television_card_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget withTelevisionScope(Widget child, {required bool enabled}) => enabled
    ? TelevisionScope(
        enabled: true,
        safeInsetPercent: 4,
        economy: false,
        chooseMode: null,
        offerMode: null,
        child: child,
      )
    : child;

Future<void> pressRemote(
  WidgetTester tester, [
  LogicalKeyboardKey key = LogicalKeyboardKey.select,
]) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> remoteBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> focusRemoteCard(WidgetTester tester, {int index = 0}) async {
  final card = find.byType(TelevisionCardFocus).at(index);
  final focus = find.descendant(of: card, matching: find.byType(Focus)).first;
  tester.widget<Focus>(focus).focusNode!.requestFocus();
  await tester.pumpAndSettle();
}

Future<void> openCardActions(WidgetTester tester, {int index = 0}) async {
  await focusRemoteCard(tester, index: index);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
  await tester.pump(const Duration(milliseconds: 510));
  await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
  await tester.pumpAndSettle();
}
