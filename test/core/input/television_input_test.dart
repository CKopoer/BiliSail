import 'package:bilisail/core/input/input_stroke.dart';
import 'package:bilisail/core/input/shortcut_dispatcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const activation = ShortcutContext(televisionKey: TelevisionKey.activation);
  const direction = ShortcutContext(televisionKey: TelevisionKey.direction);
  late ShortcutDispatcher<String> dispatcher;
  late List<String> commands;
  setUp(() {
    commands = [];
    dispatcher =
        ShortcutDispatcher<String>(
          scopeFor: (_) => CommandScope.playback,
          editorException: (_, _) => false,
          repeats: (_) => true,
        )..replaceBindings({
          const ShortcutChord('Enter'): 'fullscreen',
          const ShortcutChord('ArrowDown'): 'volume',
        });
    dispatcher.pageBindings[const ShortcutChord('ArrowDown')] = 'next';
    dispatcher.localBindings[const ShortcutChord('ArrowDown')] = 'zoom';
    void register(CommandScope scope, List<String> names, {Object? route}) {
      dispatcher.register(
        owner: scope,
        scope: scope,
        route: route,
        active: () => true,
        commands: {
          for (final name in names)
            name: (stroke) {
              commands.add('$name:${stroke.phase.name}');
              return CommandOutcome.completed;
            },
        },
      );
    }

    register(CommandScope.playback, ['fullscreen', 'volume']);
    register(CommandScope.page, ['next']);
    register(CommandScope.local, ['zoom'], route: 'image');
    addTearDown(dispatcher.dispose);
  });

  DispatchResult<String> send(
    InputPhase phase,
    ShortcutContext context, {
    String key = 'Enter',
    bool synthesized = false,
  }) => dispatcher.dispatch(
    InputStroke(
      identity: key,
      device: InputDevice.keyboard,
      phase: phase,
      sequence: 1,
      chord: ShortcutChord.parse(key),
      synthesized: synthesized,
    ),
    context,
  );

  test('only an active top-layer target takes TV directions from focus', () {
    for (final context in [
      direction,
      const ShortcutContext(
        televisionKey: TelevisionKey.direction,
        modal: true,
        topRoute: 'menu',
      ),
      const ShortcutContext(
        televisionKey: TelevisionKey.direction,
        modal: true,
        topRoute: 'image',
        editing: true,
      ),
    ]) {
      expect(send(InputPhase.down, context, key: 'ArrowDown').claimed, isFalse);
      expect(send(InputPhase.up, context, key: 'ArrowDown').claimed, isFalse);
    }
    expect(commands, isEmpty);
    const image = ShortcutContext(
      televisionKey: TelevisionKey.direction,
      modal: true,
      topRoute: 'image',
    );
    expect(send(InputPhase.down, image, key: 'ArrowDown').claimed, isTrue);
    send(
      InputPhase.repeat,
      const ShortcutContext(
        televisionKey: TelevisionKey.direction,
        modal: true,
        topRoute: 'image',
        movementAvailable: false,
      ),
      key: 'ArrowDown',
    );
    send(InputPhase.up, image, key: 'ArrowDown');
    expect(commands, ['zoom:down', 'zoom:up']);
  });

  test('recording keeps the original key and owns its release', () {
    dispatcher.recording = (stroke) {
      commands.add('record:${stroke.chord}:${stroke.phase.name}');
      return CommandOutcome.completed;
    };
    expect(send(InputPhase.down, activation).claimed, isTrue);
    dispatcher.recording = null;
    expect(send(InputPhase.up, activation).claimed, isTrue);
    expect(commands, ['record:Enter:down', 'record:Enter:up']);
  });

  test('synthetic releases, navigation and a missing Up cancel a local hold exactly once', () {
    var cancels = 0;
    void press() {
      expect(send(InputPhase.down, activation).claimed, isFalse);
      dispatcher.watchTelevisionActivation(() => cancels++);
    }

    press();
    expect(send(InputPhase.repeat, activation).claimed, isTrue);
    expect(send(InputPhase.up, activation, synthesized: true).claimed, isTrue);
    expect(cancels, 1);
    press();
    dispatcher.beforeNavigation();
    dispatcher.cancel();
    expect(cancels, 2);
    expect(send(InputPhase.up, const ShortcutContext()).claimed, isTrue);
    press();
    press();
    expect(cancels, 3);
    expect(send(InputPhase.up, activation).claimed, isFalse);
    dispatcher.cancel();
    expect(cancels, 3);
    expect(commands, isEmpty);
  });

  test('unpaired tails are consumed and protected input stays redacted', () {
    dispatcher.diagnosticsEnabled = true;
    expect(send(InputPhase.repeat, activation).claimed, isTrue);
    expect(send(InputPhase.up, activation).claimed, isTrue);
    const editor = ShortcutContext(
      televisionKey: TelevisionKey.activation,
      editing: true,
    );
    expect(send(InputPhase.down, editor).reason, DispatchReason.editorReserved);
    expect(dispatcher.diagnostics.last.chord, isNull);
    expect(send(InputPhase.up, editor).claimed, isFalse);
    expect(commands, isEmpty);
  });

  test('a direction rejected in the same frame never leaks its release', () {
    const busy = ShortcutContext(
      televisionKey: TelevisionKey.direction,
      movementAvailable: false,
    );
    expect(send(InputPhase.down, busy, key: 'ArrowDown').claimed, isTrue);
    expect(send(InputPhase.up, direction, key: 'ArrowDown').claimed, isTrue);
    expect(commands, isEmpty);
  });
}
