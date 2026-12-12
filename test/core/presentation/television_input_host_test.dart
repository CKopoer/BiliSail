import 'dart:async';

import 'package:bilisail/app/android_interface_host.dart';
import 'package:bilisail/core/input/input_stroke.dart';
import 'package:bilisail/core/input/shortcut_dispatcher.dart';
import 'package:bilisail/core/platform/android_device.dart';
import 'package:bilisail/core/presentation/app_input_host.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/app_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late ShortcutDispatcher<String> input;
  late List<String> actions;
  late ValueNotifier<AndroidCapabilities?> device;
  final navigator = GlobalKey<NavigatorState>();
  late InputRouteObserver routes;

  setUp(() {
    routes = InputRouteObserver();
    device = ValueNotifier(null);
    actions = [];
    input = ShortcutDispatcher(
      scopeFor: (_) => CommandScope.playback,
      editorException: (_, _) => false,
      repeats: (_) => true,
    );
    const bindings = [
      'ArrowDown',
      'ArrowRight',
      'Enter',
      'Ctrl+ArrowRight',
      'W',
    ];
    input.replaceBindings({
      for (final name in bindings) ShortcutChord.parse(name)!: name,
    });
    input.register(
      owner: 'player',
      scope: CommandScope.playback,
      active: () => true,
      commands: {
        for (final name in bindings)
          name: (stroke) {
            if (stroke.phase == InputPhase.down) actions.add(name);
            return CommandOutcome.completed;
          },
      },
    );
    addTearDown(input.dispose);
    addTearDown(device.dispose);
  });

  Future<void> mount(
    WidgetTester tester,
    Widget child, {
    AndroidInterfaceMode mode = AndroidInterfaceMode.television,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [routes],
        builder: (context, child) => AndroidInterfaceHost(
          device: device,
          navigatorKey: navigator,
          settings: AppSettings.defaults(androidInterfaceMode: mode),
          isRoot: () => true,
          save: (_) async {},
          child: AppInputHost<String>(
            dispatcher: input,
            routes: routes,
            child: child!,
          ),
        ),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  final activations = {
    LogicalKeyboardKey.enter: PhysicalKeyboardKey.enter,
    LogicalKeyboardKey.select: PhysicalKeyboardKey.select,
    LogicalKeyboardKey.numpadEnter: PhysicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA: PhysicalKeyboardKey.gameButtonA,
  };

  testWidgets(
    'remote and gamepad activate once per press with shortcuts on or off',
    (tester) async {
      var count = 0;
      await mount(
        tester,
        TextButton(
          autofocus: true,
          onPressed: () => count++,
          child: const Text('Submit'),
        ),
      );
      for (final enabled in [true, false]) {
        if (!enabled) input.replaceBindings(const {});
        for (final key in activations.entries) {
          final before = count;
          await tester.sendKeyDownEvent(key.key, physicalKey: key.value);
          await tester.pump();
          await tester.sendKeyRepeatEvent(key.key, physicalKey: key.value);
          await tester.sendKeyUpEvent(key.key, physicalKey: key.value);
          await tester.pumpAndSettle();
          expect(count, before + 1, reason: key.key.debugName);
        }
      }
      expect(actions, isEmpty);
    },
  );

  testWidgets(
    'a local hold receives both edges and does not trigger the enclosing action',
    (tester) async {
      final edges = <Type>[];
      await mount(
        tester,
        Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            edges.add(event.runtimeType);
            return KeyEventResult.handled;
          },
          child: const SizedBox(),
        ),
      );
      for (final key in activations.entries) {
        edges.clear();
        await tester.sendKeyDownEvent(key.key, physicalKey: key.value);
        await tester.sendKeyRepeatEvent(key.key, physicalKey: key.value);
        await tester.sendKeyUpEvent(key.key, physicalKey: key.value);
        expect(edges, [KeyDownEvent, KeyUpEvent]);
      }
      expect(actions, isEmpty);
    },
  );

  testWidgets(
    'repeat storms move at most once per frame and keep moving across focus changes',
    (tester) async {
      final nodes = List.generate(4, (_) => FocusNode());
      addTearDown(() {
        for (final node in nodes) {
          node.dispose();
        }
      });
      await mount(
        tester,
        Column(
          children: [
            for (final node in nodes)
              TextButton(
                focusNode: node,
                autofocus: node == nodes.first,
                onPressed: () {},
                child: const Text('Move'),
              ),
          ],
        ),
      );
      expect(nodes.first.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.pump();
      expect(nodes[1].hasPrimaryFocus, isTrue);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(nodes[2].hasPrimaryFocus, isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      expect(actions, isEmpty);
    },
  );

  testWidgets(
    'focusless dialogs cancel holds and isolate underlying controls',
    (tester) async {
      final edges = <Type>[];
      var cancelled = 0;
      await mount(
        tester,
        Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            edges.add(event.runtimeType);
            if (event is KeyDownEvent) {
              input.watchTelevisionActivation(() => cancelled++);
            }
            return KeyEventResult.handled;
          },
          child: const SizedBox(),
        ),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      unawaited(
        showAppDialog<void>(
          context: navigator.currentState!.overlay!.context,
          requestFocus: false,
          builder: (_) => const AlertDialog(title: Text('Overlay')),
        ),
      );
      await tester.pumpAndSettle();
      expect(cancelled, 1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(edges, [KeyDownEvent]);
      expect(actions, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(edges, [KeyDownEvent, KeyDownEvent, KeyUpEvent]);
    },
  );

  testWidgets(
    'blur and a layout switch discard held keys without swallowing fresh input',
    (tester) async {
      final edges = <Type>[];
      final focus = Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          edges.add(event.runtimeType);
          return KeyEventResult.handled;
        },
        child: const SizedBox(),
      );
      await mount(tester, focus);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      HardwareKeyboard.instance.clearState();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await mount(tester, focus, mode: AndroidInterfaceMode.standard);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(edges, [KeyDownEvent, KeyDownEvent]);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(actions, ['Enter', 'ArrowRight']);
    },
  );

  testWidgets(
    'modifiers and unrelated user bindings retain playback commands',
    (tester) async {
      await mount(tester, const SizedBox());
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      expect(actions, ['Ctrl+ArrowRight', 'W']);
    },
  );
}
