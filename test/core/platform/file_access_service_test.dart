import 'dart:io';

import 'package:bilisail/core/platform/file_access_service.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const picker = MethodChannel('bilisail/image_picker');
  final messenger = binding.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(picker, null));

  test('Linux can choose a folder independently of opening a task folder', () {
    const service = FileAccessService();
    expect(
      service.canChooseDownloadDirectory,
      Platform.isWindows ||
          Platform.isMacOS ||
          Platform.isLinux ||
          Platform.isIOS,
    );
    expect(
      service.downloadDirectoryPicker != null,
      service.canChooseDownloadDirectory,
    );
    expect(service.canOpenDirectory, Platform.isWindows || Platform.isMacOS);
    if (Platform.isIOS) expect(service.requiresDownloadDirectoryPicker, isTrue);
  });

  test('window picker forwards its view, accepts one folder and preserves cancellation', () async {
    final folder = path.join(Directory.systemTemp.absolute.path, '下载 目录');
    final pick = const FileAccessService().downloadDirectoryPicker!;
    Object? response = [folder];
    messenger.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'pickDownloadDirectory');
      expect(call.arguments, {'viewId': 78, 'initialDirectory': folder});
      if (response case final PlatformException error) throw error;
      return response;
    });
    expect(await pick(78, folder), folder);
    response = <String>[];
    expect(await pick(78, folder), isNull);
    for (final invalid in [
      null,
      ['relative'],
      [folder, folder],
      PlatformException(code: 'picker_busy'),
    ]) {
      response = invalid;
      await expectLater(pick(78, folder), throwsA(isA<AppFailure>()));
    }
  }, skip: !Platform.isWindows && !Platform.isMacOS);

  test(
    'macOS restores each task root once and reports bookmark failures',
    () async {
      final access = MacOSDownloadDirectoryAccess();
      final restored = <String>[];
      messenger.setMockMethodCallHandler(picker, (call) async {
        if (call.method == 'restoreDownloadDirectory') {
          restored.add(call.arguments as String);
          return null;
        }
        expect(call.method, 'rememberDownloadDirectory');
        throw PlatformException(code: 'bookmark_failed');
      });
      await Future.wait([
        access.restore('/old'),
        access.restore('/old'),
        access.restore('/new'),
      ]);
      await access.restore('/old');
      expect(restored, ['/old', '/new']);
      await expectLater(access.remember('/new'), throwsA(isA<AppFailure>()));
    },
  );

  test(
    'Flatpak resolves only the portal mount and rejects unavailable grants',
    () async {
      final root = await Directory.systemTemp.createTemp('bilisail_portal');
      addTearDown(() => root.delete(recursive: true));
      final mount = await Directory(path.join(root.path, 'mount')).create();
      final portal = await Link(path.join(root.path, 'doc')).create(mount.path);
      final grant = await Directory(path.join(mount.path, 'id', 'Videos'))
          .create(recursive: true);
      final selected = path.join(portal.path, 'id', 'Videos');
      Future<String> resolve(String value) =>
          FileAccessService.resolveFlatpakDirectory(value, root.path);
      expect(await resolve(selected), grant.path);
      final child = await Link(path.join(grant.path, 'child'))
          .create(root.path);
      expect(await resolve(path.join(selected, 'child')), child.path);
      expect(await resolve(child.path), child.path);
      await expectLater(
        resolve(path.join(selected, '..')),
        throwsA(isA<AppFailure>()),
      );
      await grant.delete(recursive: true);
      await expectLater(resolve(selected), throwsA(isA<AppFailure>()));
    },
    skip: !Platform.isLinux,
  );

  test(
    'Linux downloads use persistent app storage instead of host Documents',
    () async {
      final calls = <String>[];
      final support = Directory.systemTemp.absolute.path;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return support;
      });
      addTearDown(() {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });

      final directory = await const FileAccessService()
          .defaultDownloadDirectory();
      expect(calls, [
        Platform.isLinux
            ? 'getApplicationSupportDirectory'
            : 'getApplicationDocumentsDirectory',
      ]);
      expect(
        directory,
        Platform.isLinux
            ? path.join(support, 'offline')
            : path.join(support, 'BiliSail', 'offline'),
      );
    },
  );
}
