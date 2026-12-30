import 'dart:async';

import 'package:bili_player/src/media_kit_video_output.dart';
import 'package:bili_player/src/native_hdr_output.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

class _Player extends Fake implements mk.Player {}

void main() {
  group('HDR display selection', () {
    late HdrDisplaySelection display;
    setUp(() => display = HdrDisplaySelection());

    bool select({
      int view = 1,
      String? transfer = 'pq',
      String? active,
      bool poll = true,
    }) => display.shouldSelect(
      view: view,
      transfer: transfer,
      activeTransfer: active,
      visiblePoll: poll,
    );

    test('failed promotion retries once after two visible polls', () {
      expect(select(poll: false), isTrue);
      expect(select(poll: false), isFalse);
      expect(select(), isFalse);
      expect(select(), isTrue);
      display.reattach();
      for (var i = 0; i < 5; i++) {
        expect(select(), isFalse);
      }
      expect(select(view: 2), isTrue);
      expect(select(view: 2), isFalse);
      expect(select(view: 2), isTrue);
      expect(select(view: 2, transfer: 'hlg'), isTrue);
    });

    test('keeps a working sRGB layer until the host changes', () {
      expect(select(), isTrue);
      for (var i = 0; i < 5; i++) {
        expect(select(active: 'srgb'), isFalse);
      }
      display.reattach();
      expect(select(active: 'srgb', poll: false), isFalse);
      expect(select(active: 'srgb'), isTrue);
      display.reattach();
      expect(select(active: 'srgb'), isFalse);
    });

    test('healthy HDR and actual SDR displays do not reconfigure', () {
      for (final transfer in ['pq', 'hlg', 'srgb', null]) {
        expect(select(transfer: transfer), isTrue);
        display.reattach();
        for (var i = 0; i < 5; i++) {
          expect(select(transfer: transfer, active: transfer), isFalse);
        }
      }
    });
  });

  const channel = MethodChannel('bilisail/hdr_video');
  void mock(WidgetTester tester, Future<Object?> Function(MethodCall) handle) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, handle);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  testWidgets('Windows waits for PQ and shares one owner across views', (
    tester,
  ) async {
    final requests = <Map<Object?, Object?>>[];
    final releases = <Object?>[];
    mock(tester, (call) async {
      if (call.method == 'requestWindowsHdr') {
        requests.add(call.arguments as Map<Object?, Object?>);
        return requests.length == 1 ? 'pending' : 'pq';
      }
      expectSync(call.method, 'releaseWindowsHdr');
      releases.add(call.arguments);
      return null;
    });
    final session = WindowsHdrSession();
    final pending = session.request(1, () => true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(await pending, 'pq');
    expect(await session.request(2, () => true), 'pq');
    session.release();
    session.release();
    await tester.pump();
    expect(requests.map((request) => request['view']), [1, 1, 2]);
    expect(
      requests.map((request) => request['owner']).toSet(),
      releases.toSet(),
    );
    expect(releases, hasLength(1));
  });

  testWidgets('Windows ignores a late mode change after detach and reacquire', (
    tester,
  ) async {
    final first = Completer<String>();
    final owners = <Object?>[];
    final released = <Object?>[];
    mock(tester, (call) async {
      if (call.method == 'requestWindowsHdr') {
        owners.add((call.arguments as Map<Object?, Object?>)['owner']);
        return owners.length == 1 ? first.future : 'pq';
      }
      released.add(call.arguments);
      return null;
    });
    final session = WindowsHdrSession();
    final opening = session.request(2, () => true);
    await tester.pump();
    session.release();
    expect(await session.request(2, () => true), 'pq');
    first.complete('pending');
    await tester.pump();
    expect(await opening, isNull);
    expect(owners.toSet(), hasLength(2));
    expect(released, [owners.first]);
    session.release();
    await tester.pump();
    expect(released, owners);
  });

  testWidgets('Windows binding failure restores HDR and polls read-only', (
    tester,
  ) async {
    final calls = <String>[];
    mock(tester, (call) async {
      calls.add(call.method);
      return call.method == 'requestWindowsHdr' ? 'pq' : null;
    });
    final session = WindowsHdrSession();
    expect(await session.request(0, () => true), 'pq');
    session.fail();
    expect(await session.request(0, () => true), isNull);
    session.release();
    expect(calls, ['requestWindowsHdr', 'releaseWindowsHdr', 'supported']);
  });

  testWidgets('SDR support and failed direct creation preserve the view', (
    tester,
  ) async {
    final requests = <MethodCall>[];
    mock(tester, (call) async {
      requests.add(call);
      return call.method == 'supported' ? 'srgb' : null;
    });
    expect(
      await NativeHdrOutput.supportedTransfer(
        41,
        sourceTransfer: 'srgb',
        layered: true,
      ),
      'srgb',
    );
    for (final direct in [true, false]) {
      final target = await NativeHdrOutput.tryOpen(
        _Player(),
        const VideoDimensions(3840, 2160),
        41,
        'srgb',
        dolby: false,
        direct: direct,
        layered: true,
        sdrSource: true,
        decoding: VideoDecodingMode.automatic,
        isCurrent: () => true,
        profile: '',
      );
      expect(target, isNull);
    }
    expect(requests.map((call) => call.method), [
      'supported',
      'create',
      'create',
    ]);
    const base = {'view': 41, 'transfer': 'srgb', 'layered': true};
    const size = {...base, 'width': 3840, 'height': 2160};
    expect(requests.map((call) => call.arguments), [
      base,
      {...size, 'direct': true},
      size,
    ]);
  }, skip: usesAppleMetalOutput);

  testWidgets('a stale create releases the layer before touching mpv', (
    tester,
  ) async {
    final created = Completer<int>();
    final released = <Object?>[];
    mock(tester, (call) async {
      if (call.method == 'create') return created.future;
      expectSync(call.method, 'release');
      released.add(call.arguments);
      return null;
    });
    var current = true;
    final opening = NativeHdrOutput.tryOpen(
      _Player(),
      const VideoDimensions(1280, 720),
      1,
      'pq',
      dolby: false,
      decoding: VideoDecodingMode.automatic,
      profile: '',
      isCurrent: () => current,
    );
    current = false;
    created.complete(17);
    await tester.pump();
    expect(await opening, isNull);
    expect(released, [17]);
  });

  Widget layer(double width) => Center(
    child: SizedBox(width: width, height: 90, child: buildDesktopHdrSurface(8)),
  );

  testWidgets('placement follows the transformed video in physical pixels', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1600, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final calls = <Map<Object?, Object?>>[];
    mock(tester, (call) async {
      calls.add(call.arguments as Map<Object?, Object?>);
      return call.method == 'place' ? true : null;
    });
    await tester.pumpWidget(
      Transform.translate(offset: const Offset(12, -10), child: layer(160)),
    );
    expect(calls.single, {
      'id': 8,
      'owner': isA<int>(),
      'view': tester.view.viewId,
      'x': 664,
      'y': 490,
      'width': 320,
      'height': 180,
    });
    await tester.pumpWidget(const SizedBox());
    expect(calls.last, {'id': 8, 'owner': calls.first['owner']});
  });

  testWidgets('retries a failed commit without another paint, then stops', (
    tester,
  ) async {
    var placements = 0;
    mock(
      tester,
      (call) async => call.method == 'place' ? ++placements > 1 : null,
    );
    await tester.pumpWidget(layer(160));
    expect(placements, 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(placements, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(placements, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('bounds failed commits and cancels pending retries at detach', (
    tester,
  ) async {
    var placements = 0;
    mock(tester, (call) async {
      if (call.method == 'place') placements++;
      return false;
    });
    await tester.pumpWidget(layer(160));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(placements, 3);
    await tester.pumpWidget(layer(180));
    expect(placements, 4);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(placements, 4);
  });

  testWidgets('a late failure cannot move an already resized plane', (
    tester,
  ) async {
    final first = Completer<bool>();
    var placements = 0;
    mock(tester, (call) async {
      if (call.method == 'place' && ++placements == 1) return first.future;
      return true;
    });
    await tester.pumpWidget(layer(160));
    await tester.pumpWidget(layer(180));
    first.complete(false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(placements, 2);
    await tester.pumpWidget(const SizedBox());
  });
}
