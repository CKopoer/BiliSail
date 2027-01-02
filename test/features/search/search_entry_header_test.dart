import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/search/application/search_discovery_controller.dart';
import 'package:bilisail/features/search/domain/search_discovery_repository.dart';
import 'package:bilisail/features/search/presentation/search_entry_header.dart';
import 'package:bilisail/features/search/presentation/search_history_chip.dart';
import 'package:bilisail/shared/ui/full_text_tooltip.dart';
import 'package:bilisail/shared/ui/paged_scroll_viewport.dart';
import 'package:bilisail/shared/ui/scroll_collapsing_header.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('hiding full text keeps search history actions available', (
    tester,
  ) async {
    const query = '很长的搜索历史记录，显示不下时会截断';
    var searches = 0;
    var deletions = 0;
    final chip = SearchHistoryChip(
      query: query,
      onSearch: () => searches++,
      onDelete: () => deletions++,
    );
    for (final enabled in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FullTextTooltipScope(enabled: enabled, child: chip),
          ),
        ),
      );
      expect(
        findMaterialTooltip(query),
        enabled ? findsOneWidget : findsNothing,
      );
    }
    await tester.tap(find.text(query));
    await tester.longPress(find.text(query));
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('删除历史记录：$query'));
    await tester.pumpAndSettle();
    expect(searches, 1);
    expect(deletions, 1);
  });

  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);
  for (final width in [390.0, 700.0, 1200.0]) {
    testWidgets('opening search preserves page scroll at width $width', (
      tester,
    ) async {
      final mobile = width < 600;
      late ScrollController listController;
      await _mount(
        tester,
        width: width,
        inline: width >= 760,
        calls: [],
        bodyBuilder: (header) => ScrollHeaderLayout(
          enabled: mobile,
          header: mobile ? header : const SizedBox.shrink(),
          child: Column(
            children: [
              if (!mobile) header,
              Expanded(
                child: PagedScrollViewport(
                  active: true,
                  canLoadMore: false,
                  contentVersion: 0,
                  onLoadMore: () async {},
                  builder: (controller) {
                    listController = controller;
                    return ListView.builder(
                      controller: controller,
                      itemExtent: 60,
                      itemCount: 100,
                      itemBuilder: (_, index) => Text('row $index'),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
      final nested = tester.state<NestedScrollViewState>(
        find.byType(NestedScrollView),
      );
      // Leave the narrow header partly visible so its field can be tapped.
      if (mobile) {
        nested.outerController.jumpTo(12);
      } else {
        listController.jumpTo(480);
      }
      await tester.pumpAndSettle();
      final outerOffset = nested.outerController.offset;
      final innerOffset = listController.offset;
      final row = find.text(mobile ? 'row 0' : 'row 10');
      final rowRect = tester.getRect(row);
      final field = find.byKey(const ValueKey('workspace-search'));
      final fieldTop = tester.getTopLeft(field).dy;
      expect(
        find.descendant(of: field, matching: find.byIcon(Icons.search)),
        findsOneWidget,
      );

      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(nested.outerController.offset, outerOffset);
      expect(listController.offset, innerOffset);
      if (mobile) {
        expect(
          find.byKey(const ValueKey('search-discovery-page')),
          findsOneWidget,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.enterText(
          find.byKey(const ValueKey('search-page-input')),
          '搜索草稿',
        );
        await tester.pumpAndSettle();
        expect(nested.outerController.offset, outerOffset);
        expect(listController.offset, innerOffset);
        tester.view.resetViewInsets();
        await tester.pageBack();
      } else {
        expect(find.text('搜索历史'), findsOneWidget);
        expect(tester.getRect(row), rowRect);
        expect(tester.getTopLeft(field).dy, fieldTop);
        await tester.enterText(field, '保留页面位置' * 20);
        await tester.pumpAndSettle();
        expect(nested.outerController.offset, outerOffset);
        expect(listController.offset, innerOffset);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await tester.pumpAndSettle();
      expect(nested.outerController.offset, outerOffset);
      expect(listController.offset, innerOffset);
      expect(tester.getRect(row), rowRect);
      expect(tester.getTopLeft(field).dy, fieldTop);
      expect(tester.takeException(), isNull);
    }, variant: desktop);
  }

  testWidgets(
    'inline search slides to center, blurs tabs, follows field and closes with Escape',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      final field = find.byKey(const ValueKey('workspace-search'));
      final account = find.byKey(const ValueKey('search-account'));
      final initial = tester.getRect(field);
      final initialAccount = tester.getRect(account);
      await tester.tap(field);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      expect(tester.getRect(field).left, greaterThan(initial.left));
      expect(tester.getRect(account), initialAccount);
      expect(account.hitTestable(), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.getCenter(field).dx, closeTo(600, 1));
      expect(tester.getRect(account), initialAccount);
      expect(account.hitTestable(), findsOneWidget);
      expect(find.text('搜索历史'), findsOneWidget);
      expect(find.text('热搜'), findsOneWidget);
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: find.text('推荐分类'),
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isTrue,
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('search-discovery-panel')))
            .dx,
        closeTo(tester.getTopLeft(field).dx, 1),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      expect(tester.getRect(account), initialAccount);
      expect(account.hitTestable(), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('搜索历史'), findsNothing);
      expect(tester.getRect(field), initial);
      expect(tester.getRect(account), initialAccount);
    },
    variant: desktop,
  );

  testWidgets(
    'inline search stays focused and centered during context menu edits',
    (tester) async {
      final clipboard = _TestClipboard(tester);
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      final field = find.byKey(const ValueKey('workspace-search'));
      final panel = find.byKey(const ValueKey('search-discovery-panel'));
      final initial = tester.getRect(field);
      await tester.enterText(field, '搜索草稿');
      await tester.pumpAndSettle();
      final expanded = tester.getRect(field);
      final input = tester.widget<TextField>(field);
      final labels = MaterialLocalizations.of(tester.element(field));
      expect(expanded.center.dx, closeTo(600, 1));

      Future<void> choose(String label) async {
        await tester.tap(
          field,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        final press = await tester.startGesture(
          tester.getCenter(find.text(label)),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(input.focusNode!.hasFocus, isTrue, reason: label);
        await press.up();
        await press.removePointer();
        await tester.pumpAndSettle();
        expect(input.focusNode!.hasFocus, isTrue, reason: label);
        expect(tester.getRect(field), expanded, reason: label);
        expect(panel, findsOneWidget, reason: label);
      }

      await choose(labels.selectAllButtonLabel);
      expect(
        input.controller!.selection,
        TextSelection(baseOffset: 0, extentOffset: '搜索草稿'.length),
      );
      await choose(labels.copyButtonLabel);
      expect(clipboard.text, '搜索草稿');
      clipboard.text = '替换内容';
      await choose(labels.pasteButtonLabel);
      expect(input.controller!.text, '替换内容');
      expect(calls, isEmpty);

      await tester.tap(
        find.byKey(const ValueKey('outside')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(input.focusNode!.hasFocus, isFalse);
      expect(tester.getRect(field), initial);
      expect(panel, findsNothing);
    },
    variant: desktop,
  );

  testWidgets(
    'touch long press pastes into the focused wide search field',
    (tester) async {
      _TestClipboard(tester, text: '搜索草稿');
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      final entry = find.byKey(const ValueKey('workspace-search'));
      await tester.tap(entry);
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      final editor = tester.widget<EditableText>(field);
      final initialLeft = tester.getTopLeft(field).dx;
      await tester.longPress(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste'));
      await tester.pumpAndSettle();
      expect(editor.controller.text, '搜索草稿');
      expect(editor.focusNode.hasFocus, isTrue);
      expect(tester.getTopLeft(field).dx, initialLeft);
      expect(
        find.byKey(const ValueKey('search-discovery-panel')),
        findsOneWidget,
      );
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }),
  );

  testWidgets(
    'a retained mobile draft can be selected only on the search page',
    (tester) async {
      final clipboard = _TestClipboard(tester);
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      final entry = find.byKey(const ValueKey('workspace-search'));
      final input = find.byKey(const ValueKey('search-page-input'));
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.enterText(input, 'hello world');
      await tester.pageBack();
      await tester.pumpAndSettle();
      final preview = tester.widget<TextField>(entry);
      final draft = preview.controller!.value;
      final field = find.byType(EditableText);
      Future<void> longPressFirstWord() async {
        await tester.longPressAt(
          tester.getRect(field).centerLeft + const Offset(12, 0),
        );
        await tester.pumpAndSettle();
      }

      await longPressFirstWord();
      expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
      expect(preview.controller!.value, draft);
      expect(preview.focusNode!.hasFocus, isFalse);
      expect(input, findsNothing);

      await tester.tap(entry);
      await tester.pumpAndSettle();
      final editor = tester.state<EditableTextState>(field);
      final controller = editor.widget.controller;
      expect(controller.text, 'hello world');
      await longPressFirstWord();
      await tester.tap(find.textContaining(RegExp('Select [Aa]ll')));
      await tester.pumpAndSettle();
      expect(controller.selection.textInside(controller.text), 'hello world');

      final render = editor.renderEditable;
      final endpoints = render.getEndpointsForSelection(controller.selection);
      final end = endpoints.last.point;
      await tester.dragFrom(
        render.localToGlobal(end) + const Offset(2, 4),
        (endpoints.first.point - end) / 2,
      );
      await tester.pumpAndSettle();
      final selected = controller.selection.textInside(controller.text);
      expect(selected, isNotEmpty);
      expect(selected.length, lessThan(controller.text.length));
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(clipboard.text, selected);
      expect(editor.widget.focusNode.hasFocus, isTrue);
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final width in [760.0, 1600.0]) {
    testWidgets(
      'inline search keeps account visible and clickable at width $width',
      (tester) async {
        var accountTaps = 0;
        await _mount(
          tester,
          width: width,
          inline: true,
          calls: [],
          leadingWidth: 88,
          onAccountTap: () => accountTaps++,
        );
        final field = find.byKey(const ValueKey('workspace-search'));
        final account = find.byKey(const ValueKey('search-account'));
        final initialAccount = tester.getRect(account);
        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(tester.getRect(account), initialAccount);
        expect(tester.getCenter(field).dx, closeTo(width / 2, 1));
        expect(tester.getRect(field).left, greaterThan(initialAccount.right));
        await tester.tap(account);
        await tester.pumpAndSettle();
        expect(accountTaps, 1);
        expect(find.text('搜索历史'), findsNothing);
        expect(tester.getRect(account), initialAccount);
        expect(tester.takeException(), isNull);
      },
      variant: desktop,
    );
  }

  testWidgets(
    'separate row stays in place; history expands and clears; hot label searches keyword',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 700, inline: false, calls: calls);
      final field = find.byKey(const ValueKey('workspace-search'));
      final initial = tester.getRect(field);
      await tester.tap(field);
      await tester.pumpAndSettle();
      expect(tester.getRect(field), initial);
      expect(find.text('历史11'), findsNothing);
      await tester.tap(find.text('展开更多'));
      await tester.pumpAndSettle();
      expect(find.text('历史11'), findsOneWidget);
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(find.text('暂无搜索历史'), findsOneWidget);
      await tester.tap(find.text('展示热搜'));
      await tester.pumpAndSettle();
      expect(calls, ['查询热搜']);
      expect(tester.widget<TextField>(field).controller!.text, '查询热搜');
      expect(find.text('搜索历史'), findsNothing);
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(('search-history', '查询热搜'))),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('outside')));
      await tester.pumpAndSettle();
      expect(find.text('搜索历史'), findsNothing);
    },
    variant: desktop,
  );

  testWidgets(
    'wide mobile search retains the submitted query for editing and searching again',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 900, inline: true, calls: calls);
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('search-discovery-page')),
        findsOneWidget,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.enterText(
        find.byKey(const ValueKey('search-page-input')),
        ' 手机搜索 ',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(calls, ['手机搜索']);
      expect(find.byKey(const ValueKey('search-discovery-page')), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('workspace-search')))
            .controller!
            .text,
        '手机搜索',
      );
      await tester.tap(findMaterialTooltip('搜索'));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('search-page-input'));
      expect(tester.widget<TextField>(input).controller!.text, '手机搜索');
      expect(
        ProviderScope.containerOf(tester.element(input))
            .read(searchDiscoveryControllerProvider)
            .history,
        contains('手机搜索'),
      );
      await tester.enterText(input, '手机搜索 教程');
      await tester.tap(find.widgetWithText(TextButton, '搜索'));
      await tester.pumpAndSettle();
      expect(calls, ['手机搜索', '手机搜索 教程']);
      expect(find.byKey(const ValueKey('search-discovery-page')), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('workspace-search')))
            .controller!
            .text,
        '手机搜索 教程',
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'wide Android search keeps its layout during keyboard inset changes',
    (tester) async {
      const closedPadding = FakeViewPadding(
        left: 12,
        top: 24,
        right: 48,
        bottom: 24,
      );
      tester.view.viewPadding = closedPadding;
      tester.view.padding = closedPadding;
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetPadding);

      // Keep the viewport shorter than the history and trending content.
      const height = 400.0;
      await _mount(tester, width: 900, height: height, inline: true, calls: []);
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();

      final input = find.byKey(const ValueKey('search-page-input'));
      final panel = find.byKey(const ValueKey('search-discovery-panel'));
      final submit = find.widgetWithText(TextButton, '搜索');
      final editor = tester.widget<EditableText>(
        find.descendant(of: input, matching: find.byType(EditableText)),
      );
      final inputRect = tester.getRect(input);
      final panelRect = tester.getRect(panel);
      final submitRect = tester.getRect(submit);
      expect(panelRect.left, 12);
      expect(panelRect.right, 852);
      expect(panelRect.bottom, height);

      for (final bottom in [100.0, 300.0, 150.0, 0.0, 300.0]) {
        // Some Android devices move the side navigation inset when the IME
        // appears, so viewPadding can change along with viewInsets.
        final padding = bottom == 0
            ? closedPadding
            : const FakeViewPadding(left: 12, top: 24);
        tester.view.viewPadding = padding;
        tester.view.padding = padding;
        tester.view.viewInsets = FakeViewPadding(bottom: bottom);
        await tester.pump();

        expect(tester.getRect(input), inputRect);
        expect(tester.getRect(submit), submitRect);
        final visiblePanel = tester.getRect(panel);
        expect(visiblePanel.topLeft, panelRect.topLeft);
        expect(visiblePanel.width, panelRect.width);
        expect(visiblePanel.bottom, height - bottom);
        expect(editor.focusNode.hasFocus, isTrue);
      }

      // A real window resize still picks up the new safe area while editing.
      tester.view.physicalSize = const Size(780, height);
      const resizedPadding = FakeViewPadding(left: 30, top: 24, right: 16);
      tester.view.viewPadding = resizedPadding;
      tester.view.padding = resizedPadding;
      await tester.pump();

      expect(tester.getRect(input).left, inputRect.left + 18);
      expect(tester.getRect(panel).left, 30);
      expect(tester.getRect(panel).right, 764);
      await tester.enterText(input, '继续输入');
      expect(editor.controller.text, '继续输入');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'short desktop viewport and large text keep panel within window',
    (tester) async {
      await _mount(
        tester,
        width: 800,
        inline: true,
        calls: [],
        height: 320,
        scale: 2,
      );
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      final panel = tester.getRect(
        find.byKey(const ValueKey('search-discovery-panel')),
      );
      expect(panel.bottom, lessThanOrEqualTo(320));
      expect(panel.left, greaterThanOrEqualTo(0));
      expect(panel.right, lessThanOrEqualTo(800));
      expect(tester.takeException(), isNull);
    },
    variant: desktop,
  );
  testWidgets(
    'cancelled mobile input remains a draft and does not create history',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 390, inline: false, calls: calls);
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('search-page-input')),
        '未提交的草稿',
      );
      await tester.flingFrom(const Offset(5, 350), const Offset(80, 0), 650);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-discovery-page')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('search-page-input')))
            .controller
            ?.text,
        '未提交的草稿',
      );
      expect(
        find.byKey(const ValueKey(('search-history', '未提交的草稿'))),
        findsNothing,
      );
      expect(calls, isEmpty);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'hover and long press reveal a corner delete button without searching',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey(('search-history', '历史0')));
      final remove = findMaterialTooltip('删除历史记录：历史0');
      expect(remove, findsNothing);
      final rect = tester.getRect(first);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1100, 700));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(rect.center);
      await tester.pumpAndSettle();
      expect(remove, findsOneWidget);
      expect(tester.getRect(first), rect);
      expect(tester.getCenter(remove).dx, greaterThan(rect.center.dx));
      expect(tester.getCenter(remove).dy, lessThan(rect.center.dy));
      await mouse.moveTo(const Offset(1100, 700));
      await tester.pumpAndSettle();
      expect(remove, findsNothing);
      await tester.longPress(first);
      await tester.pumpAndSettle();
      expect(remove, findsOneWidget);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(calls, isEmpty);
      expect(find.text('搜索历史'), findsOneWidget);
      expect(find.byType(SearchHistoryChip), findsNWidgets(10));
    },
    variant: desktop,
  );

  testWidgets(
    'privacy toggle skips new history; candidate and history clicks retain the query',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      final field = find.byKey(const ValueKey('workspace-search'));
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('search-history-recording')));
      await tester.pumpAndSettle();
      expect(find.text('已关闭历史记录，新搜索不会保存'), findsOneWidget);
      await tester.enterText(field, '新搜索');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey(('search-suggestion', '新搜索建议'))),
      );
      await tester.pumpAndSettle();
      expect(calls, ['新搜索建议']);
      expect(tester.widget<TextField>(field).controller!.text, '新搜索建议');
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey(('search-history', '新搜索建议'))),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('search-history-recording')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(('search-history', '历史2'))));
      await tester.pumpAndSettle();
      expect(calls, ['新搜索建议', '历史2']);
      expect(tester.widget<TextField>(field).controller!.text, '历史2');
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<SearchHistoryChip>(find.byType(SearchHistoryChip))
            .first
            .query,
        '历史2',
      );
    },
    variant: desktop,
  );

  testWidgets(
    'keyboard submit retains an editable query; blank submit retains open search',
    (tester) async {
      final calls = <String>[];
      await _mount(tester, width: 1200, inline: true, calls: calls);
      final field = find.byKey(const ValueKey('workspace-search'));
      await tester.enterText(field, ' 键盘搜索 ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(calls, ['键盘搜索']);
      expect(tester.widget<TextField>(field).controller!.text, '键盘搜索');
      expect(
        tester.widget<TextField>(field).controller!.selection,
        TextSelection.collapsed(offset: '键盘搜索'.length),
      );
      await tester.enterText(field, '键盘搜索 教程');
      await tester.tap(findMaterialTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(calls, ['键盘搜索', '键盘搜索 教程']);
      expect(tester.widget<TextField>(field).controller!.text, '键盘搜索 教程');
      await tester.enterText(field, '   ');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(calls, ['键盘搜索', '键盘搜索 教程']);
      expect(find.text('搜索历史'), findsOneWidget);
    },
    variant: desktop,
  );
}

final class _TestClipboard {
  _TestClipboard(WidgetTester tester, {this.text = ''}) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        switch (call.method) {
          case 'Clipboard.hasStrings':
            return {'value': text.isNotEmpty};
          case 'Clipboard.setData':
            text = (call.arguments as Map)['text'] as String;
          case 'Clipboard.getData':
            return {'text': text};
        }
        return null;
      },
    );
  }

  String text;
}

Future<void> _mount(
  WidgetTester tester, {
  required double width,
  required bool inline,
  required List<String> calls,
  double height = 800,
  double scale = 1,
  double leadingWidth = 44,
  VoidCallback? onAccountTap,
  Widget Function(Widget header)? bodyBuilder,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
  });

  final text = TextEditingController();
  final recording = StateProvider<bool>((ref) => true);
  addTearDown(text.dispose);
  final header = SearchEntryHeader(
    leading: SizedBox(
      width: leadingWidth,
      child: IconButton(
        key: const ValueKey('search-account'),
        onPressed: onAccountTap ?? () {},
        icon: const Icon(Icons.person),
      ),
    ),
    trailing: const SizedBox(width: 8),
    controller: text,
    onSearch: calls.add,
    inlineNavigation: inline,
    navigation: const Text('推荐分类'),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        searchDiscoveryRepositoryProvider.overrideWithValue(_Repository()),
        searchHistoryRecordingProvider.overrideWith(
          (ref) => ref.watch(recording),
        ),
        searchHistoryRecordingWriterProvider.overrideWith(
          (ref) =>
              (value) async => ref.read(recording.notifier).state = value,
        ),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body:
              bodyBuilder?.call(header) ??
              Column(
                children: [
                  header,
                  const Expanded(child: SizedBox()),
                  TextButton(
                    key: const ValueKey('outside'),
                    onPressed: () {},
                    child: const Text('其他内容'),
                  ),
                ],
              ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

final class _Repository implements SearchDiscoveryRepository {
  List<String> history = List.generate(12, (i) => '历史$i');
  @override
  Future<List<String>> loadHistory(String scope) async => history;
  @override
  Future<void> saveHistory(String scope, List<String> history) async {
    this.history = history;
  }

  @override
  Future<List<String>> loadSuggestions(
    String query,
    RequestCancellation cancellation,
  ) async => ['$query建议'];

  @override
  Future<List<SearchTrend>> loadTrending(
    RequestCancellation cancellation,
  ) async => [const SearchTrend(keyword: '查询热搜', label: '展示热搜')];
}
