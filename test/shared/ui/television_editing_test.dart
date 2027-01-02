import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/features/search/presentation/search_entry_header.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:bilisail/features/settings/presentation/shortcut_settings_section.dart';
import 'package:bilisail/shared/ui/television_step_slider.dart';
import 'package:bilisail/shared/ui/television_text_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _ime = MethodChannel('dev.bilisail.bilisail/text_input');
const _select = LogicalKeyboardKey.select;
const _enter = LogicalKeyboardKey.enter;
const _right = LogicalKeyboardKey.arrowRight;
const _left = LogicalKeyboardKey.arrowLeft;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> _pump(WidgetTester tester, Widget child, {bool tv = true}) async {
  tester.view.physicalSize = const Size(960, 540);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: TelevisionScope(
        enabled: tv,
        safeInsetPercent: 4,
        economy: false,
        chooseMode: null,
        offerMode: null,
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('compact TV search keeps its icon when a filter is active', (
    tester,
  ) async {
    for (final query in ['', '音乐']) {
      await _pump(
        tester,
        TelevisionSearchButton(iconOnly: true, query: query, onPressed: () {}),
      );
      expect(find.byIcon(Icons.search), findsOneWidget);
      final button = tester.widget<IconButton>(find.byType(IconButton));
      expect(button.isSelected, query.isNotEmpty);
      expect(button.tooltip, query.isEmpty ? '搜索' : '搜索 · 音乐');
    }
  });

  testWidgets(
    'private numeric drafts stay masked and suppress IME suggestions',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_ime, (call) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(_ime, null));
      final text = TextEditingController(text: '占位文字');
      addTearDown(text.dispose);
      await _pump(
        tester,
        TelevisionTextField(
          controller: text,
          label: '受保护字段',
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
        ),
      );
      expect(find.text('占位文字'), findsNothing);
      await _press(tester, _select);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.keyboardType, TextInputType.number);
      expect(field.obscureText, isTrue);
      expect(field.enableInteractiveSelection, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.autocorrect, isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await _press(tester, _right);
      }
      await _press(tester, _enter);
      expect(find.text('占位文字'), findsNothing);
      expect(find.text('0'), findsOneWidget);
      expect(find.text('a'), findsNothing);
    },
  );

  testWidgets(
    'returning from input settings re-probes for the same owner only',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      final methods = <String>[];
      var current = true;
      var available = false;
      messenger.setMockMethodCallHandler(_ime, (call) async {
        methods.add(call.method);
        return call.method == 'openSettings' || available;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_ime, null));
      final text = TextEditingController();
      addTearDown(text.dispose);
      await _pump(
        tester,
        TelevisionTextField(
          controller: text,
          label: '编辑',
          autofocus: true,
          stillCurrent: () => current,
        ),
      );
      await _press(tester, _select);
      await _press(tester, _enter);
      await _press(tester, _up);
      for (var i = 0; i < 4; i++) {
        await _press(tester, _right);
      }
      await _press(tester, _select);
      expect(methods, ['available', 'openSettings']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      available = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(methods.last, 'available');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'a',
      );
      tester.testTextInput.enterText('切换账号前的内容');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      current = false;
      await _press(tester, _enter);
      expect(text.text, isEmpty);
    },
  );

  testWidgets(
    'D-pad edits a search draft and only the search button submits it',
    (tester) async {
      final text = TextEditingController();
      addTearDown(text.dispose);
      final calls = <String>[];
      await _pump(
        tester,
        Column(
          children: [
            FilledButton(
              autofocus: true,
              onPressed: () {},
              child: const Text('起点'),
            ),
            SearchEntryHeader(controller: text, onSearch: calls.add),
          ],
        ),
      );
      await _press(tester, _down);
      await _press(tester, _select);
      expect(find.text('搜索历史'), findsOneWidget);
      expect(find.text('热搜'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await _press(tester, _enter);
      expect(find.textContaining('未检测到可用输入法'), findsOneWidget);
      await _press(tester, _select);
      await _press(tester, _right);
      await _press(tester, _enter);
      expect(text.text, isEmpty);
      await _press(tester, _up);
      await _press(tester, _select);
      expect(text.text, 'ab');
      expect(find.text('搜索联想'), findsOneWidget);
      expect(calls, isEmpty);
      await _press(tester, _right);
      await _press(tester, _enter);
      expect(calls, ['ab']);
    },
  );

  testWidgets(
    'closing IME does not save, cancel restores original focus and draft',
    (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_ime, (call) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(_ime, null));
      final text = TextEditingController(text: '原文');
      addTearDown(text.dispose);
      await _pump(
        tester,
        TelevisionTextField(controller: text, label: '评论', autofocus: true),
      );
      await _press(tester, _select);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.enterText('中文草稿');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(text.text, '原文');
      await _back(tester);
      expect(find.byType(Dialog), findsNothing);
      expect(text.text, '原文');
      await _press(tester, _enter);
      tester.testTextInput.enterText('已保存');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await _press(tester, _select);
      expect(text.text, '已保存');
    },
  );

  testWidgets(
    'slider only consumes horizontal movement after activation and cancels on Back',
    (tester) async {
      final saved = <double>[];
      await _pump(
        tester,
        Row(
          children: [
            TextButton(onPressed: () {}, child: const Text('其他')),
            TelevisionStepSlider(
              autofocus: true,
              label: '步长',
              value: 3,
              min: 1,
              max: 4,
              divisions: 3,
              save: saved.add,
            ),
          ],
        ),
      );
      await _press(tester, _left);
      await _press(tester, _select);
      expect(find.byType(AlertDialog), findsNothing);
      await _press(tester, _right);
      await _press(tester, _enter);
      await _press(tester, _right);
      await _press(tester, _right);
      expect(find.textContaining('◀   4'), findsOneWidget);
      await _back(tester);
      expect(saved, isEmpty);
      await _press(tester, _select);
      await tester.sendKeyDownEvent(_left);
      await tester.sendKeyRepeatEvent(_left);
      await tester.sendKeyRepeatEvent(_left);
      await tester.sendKeyUpEvent(_left);
      await tester.pumpAndSettle();
      await _press(tester, _enter);
      expect(saved, [2]);
    },
  );

  testWidgets(
    'shortcut settings preserve conventional sliders for non-TV layouts',
    (tester) async {
      final content = SingleChildScrollView(
        child: ShortcutSettingsSection(
          settings: const ShortcutSettings.defaults(),
          save: (_) async {},
        ),
      );
      await _pump(tester, content);
      expect(find.byType(TelevisionStepSlider), findsNWidgets(2));
      await _pump(tester, content, tv: false);
      expect(find.byType(TelevisionStepSlider), findsNothing);
      expect(find.byType(Slider), findsNWidgets(2));
    },
  );
}
