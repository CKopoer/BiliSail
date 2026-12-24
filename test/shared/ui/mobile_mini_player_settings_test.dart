import 'package:bilisail/core/platform/picture_in_picture_service.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/mobile_mini_player_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final supported in [true, false]) {
    testWidgets(
      'mobile mini player picker, device support $supported',
      (tester) async {
        const channel = MethodChannel('bilisail/picture_in_picture');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async => supported);
        addTearDown(() {
          messenger.setMockMethodCallHandler(channel, null);
          channel.setMethodCallHandler(null);
        });
        final service = PictureInPictureService(
          platform: defaultTargetPlatform,
        );
        var settings = const AppSettings.defaults(
          mobileMiniPlayerMode: MobileMiniPlayerMode.system,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => MobileMiniPlayerSettings(
                  service: service,
                  settings: settings,
                  onUpdate: (change) async =>
                      setState(() => settings = change(settings)),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final auto = find.text('返回时自动小窗');
        final picker = find.text('小窗播放方式');
        if (!supported) {
          expect(find.textContaining('设备不支持画中画'), findsOneWidget);
          expect(auto, findsOneWidget);
          await tester.tap(picker);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<ListTile>(find.widgetWithText(ListTile, '应用外小窗'))
                .enabled,
            isFalse,
          );
          expect(settings.mobileMiniPlayerMode, MobileMiniPlayerMode.system);
          return;
        }
        expect(auto, findsNothing);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用内小窗'));
        await tester.pumpAndSettle();
        expect(settings.mobileMiniPlayerMode, MobileMiniPlayerMode.inApp);
        expect(settings.autoMiniPlayerOnBack, isFalse);
        await tester.tap(auto);
        await tester.pumpAndSettle();
        expect(settings.autoMiniPlayerOnBack, isTrue);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用外小窗'));
        await tester.pumpAndSettle();
        expect(auto, findsNothing);
        expect(settings.mobileMiniPlayerMode, MobileMiniPlayerMode.system);
        expect(settings.autoMiniPlayerOnBack, isTrue);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }
}
