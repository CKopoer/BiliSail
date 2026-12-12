import 'package:bilisail/features/video/domain/interactive_video_repository.dart';
import 'package:bilisail/features/video/presentation/video_branch_choices.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/television_test_host.dart';

void main() {
  testWidgets(
    'TV waits for the choices, then focuses a single branch or retry',
    (tester) async {
      final actions = <String>[];
      Future<void> show(
        AsyncValue<List<InteractiveVideoChoice>> choices,
      ) async {
        await tester.pumpWidget(
          withTelevisionScope(
            enabled: true,
            MaterialApp(
              home: Scaffold(
                body: VideoBranchChoices(
                  choices: choices,
                  onRetry: () => actions.add('retry'),
                  onReplay: () => actions.add('replay'),
                  onRestart: () => actions.add('root'),
                  onChoose: (choice) => actions.add(choice.edgeId),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(const AsyncLoading());
      await pressRemote(tester);
      expect(actions, isEmpty);
      await show(
        const AsyncData([
          InteractiveVideoChoice(edgeId: '1', cid: '11', label: '路线一'),
          InteractiveVideoChoice(edgeId: '2', cid: '11', label: '路线二'),
        ]),
      );
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      expect(actions, isEmpty);
      await pressRemote(tester);
      expect(actions, ['2']);
      await show(AsyncError(StateError('offline'), StackTrace.current));
      await pressRemote(tester);
      expect(actions.last, 'retry');
      await show(const AsyncData([]));
      await pressRemote(tester);
      expect(actions.last, 'root');
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      await pressRemote(tester);
      expect(actions, ['2', 'retry', 'root', 'replay']);
    },
  );
}
