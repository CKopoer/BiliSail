import 'package:flutter_test/flutter_test.dart';

Future<void> chooseSetting(
  WidgetTester tester,
  String title,
  String option,
) async {
  final label = find.text(title);
  await tester.ensureVisible(label);
  await tester.pumpAndSettle();
  await tester.tap(label);
  await tester.pumpAndSettle();
  final choice = find.text(option).last;
  await tester.ensureVisible(choice);
  await tester.pumpAndSettle();
  await tester.tap(choice);
  await tester.pumpAndSettle();
}
