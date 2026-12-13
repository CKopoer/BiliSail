import 'package:bilisail/features/feed/domain/pgc_filter.dart';
import 'package:bilisail/features/feed/presentation/pgc_filter_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';
import '../../support/television_test_host.dart';

const _groups = [
  PgcFilterGroup(
    field: 'order',
    name: '排序',
    options: [
      (name: '追番人数', value: '3'),
      (name: '更新时间', value: '0'),
      (name: '最高评分', value: '4'),
      (name: '播放数量', value: '2'),
      (name: '开播时间', value: '5'),
    ],
    reversibleOrders: {'3', '0', '2', '5'},
  ),
  PgcFilterGroup(
    field: 'is_finish',
    name: '状态',
    options: [
      (name: '全部', value: '-1'),
      (name: '完结', value: '1'),
      (name: '连载', value: '0'),
    ],
  ),
  PgcFilterGroup(
    field: 'season_status',
    name: '付费',
    options: [
      (name: '全部', value: '-1'),
      (name: '免费', value: '1'),
      (name: '付费', value: '2,6'),
      (name: '大会员', value: '4,6'),
    ],
  ),
];

void main() {
  final toggle = find.byKey(const ValueKey('pgc-filter-toggle'));
  final changes = <Map<String, String>>[];

  Future<void> mount(
    WidgetTester tester, {
    double width = 800,
    double scale = 1,
    bool television = false,
    List<PgcFilterGroup> groups = _groups,
  }) async {
    changes.clear();
    await tester.pumpWidget(
      withTelevisionScope(
        enabled: television,
        MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.windows,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: SizedBox(
              width: width,
              child: StatefulBuilder(
                builder: (context, setState) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: PgcFilterBar(
                    groups: groups,
                    selection: changes.lastOrNull ?? const {},
                    onChanged: (selection) =>
                        setState(() => changes.add(selection)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'only reversible orders toggle and changing order clears direction',
    (tester) async {
      await mount(tester);
      await tap(tester, find.text('追番人数 ↓'));
      expect(changes.last, {'sort': '1'});
      await tap(tester, find.text('追番人数 ↑'));
      expect(changes.last, isEmpty);
      await tap(tester, find.text('更新时间'));
      expect(changes.last, {'order': '0'});
      await tap(tester, find.text('更新时间 ↓'));
      expect(changes.last, {'order': '0', 'sort': '1'});
      await tap(tester, find.text('最高评分'));
      expect(changes.last, {'order': '4'});
      await tap(tester, find.text('最高评分'));
      expect(changes, hasLength(5));
      await tap(tester, find.text('追番人数'));
      expect(changes.last, isEmpty);
    },
  );

  testWidgets(
    'filters apply immediately, count while collapsed and reset together',
    (tester) async {
      await mount(tester);
      expect(find.text('状态'), findsNothing);
      await tap(tester, find.text('追番人数 ↓'));
      await tap(tester, toggle);
      await tap(tester, find.text('连载'));
      await tap(tester, find.text('连载'));
      expect(changes, hasLength(2));
      expect(changes.last, {'sort': '1', 'is_finish': '0'});
      await tap(tester, find.text('大会员'));
      expect(changes.last, {
        'sort': '1',
        'is_finish': '0',
        'season_status': '4,6',
      });
      await tap(tester, toggle);
      expect(find.text('筛选 2'), findsOneWidget);
      expect(find.text('大会员'), findsNothing);
      await tap(tester, toggle);
      await tap(tester, find.byKey(const ValueKey('pgc-filter-is_finish--1')));
      expect(changes.last, {'sort': '1', 'season_status': '4,6'});
      await tap(tester, findMaterialTooltip('重置筛选'));
      expect(changes.last, isEmpty);
      expect(find.text('筛选'), findsOneWidget);
      expect(find.text('追番人数 ↓'), findsOneWidget);
      expect(findMaterialTooltip('重置筛选'), findsNothing);
    },
  );

  testWidgets('narrow large text keeps wheel and touch choices accessible', (
    tester,
  ) async {
    await mount(tester, width: 320, scale: 2);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getCenter(find.text('追番人数 ↓')),
        scrollDelta: const Offset(0, 1200),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('开播时间'));
    expect(changes.last, {'order': '5'});
    await tap(tester, toggle);
    await tester.drag(find.text('全部').last, const Offset(-460, 0));
    await tester.pumpAndSettle();
    await tap(tester, find.text('大会员'));
    await tap(tester, toggle);
    expect(find.text('1'), findsOneWidget);
    await tap(tester, toggle);
    expect(find.text('大会员').hitTestable(), findsOneWidget);
    expect(changes.last, {'order': '5', 'season_status': '4,6'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('remote focus reveals orders without applying until activation', (
    tester,
  ) async {
    await mount(tester, width: 320, television: true);
    Focus.of(tester.element(find.text('追番人数 ↓'))).requestFocus();
    await tester.pumpAndSettle();
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    expect(changes, isEmpty);
    expect(find.text('最高评分').hitTestable(), findsOneWidget);
    await pressRemote(tester, LogicalKeyboardKey.enter);
    expect(changes.single, {'order': '4'});
  });

  testWidgets('empty groups have no controls', (tester) async {
    await mount(
      tester,
      groups: const [PgcFilterGroup(field: 'order', name: '排序', options: [])],
    );
    expect(toggle, findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });
}
