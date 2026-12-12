import 'dart:convert';
import 'dart:io';

import 'package:bilisail/core/logging/core_diagnostic_log.dart';
import 'package:bilisail/features/downloads/data/android_public_download_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'folder pages keep their trusted path and request only the selected window',
    () async {
      const storage = AndroidPublicDownloadStorage();
      const channel = MethodChannel('dev.bilisail/download_storage');
      final calls = <MethodCall>[];
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return {
          'folders': [
            {'path': '/test/b', 'name': 'b'},
          ],
          'truncated': true,
        };
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final page = await storage.listDirectoryPage(
        '/test',
        offset: 2016,
        limit: 24,
      );
      expect(calls.single.method, 'listDirectories');
      expect(calls.single.arguments, {
        'directory': '/test',
        'offset': 2016,
        'limit': 24,
      });
      expect(page.truncated, isTrue);
      expect(page.folders.single.name, 'b');
      await expectLater(
        storage.listDirectoryPage('/test', offset: -1, limit: 24),
        throwsA(anything),
      );
      await expectLater(
        storage.listDirectoryPage('/test', offset: 0, limit: 2001),
        throwsA(anything),
      );
      expect(calls.length, 1);
    },
  );

  test('media scan results reach the core log with safe fields only', () async {
    final directory = await Directory.systemTemp.createTemp('scan_logs_');
    addTearDown(() => directory.delete(recursive: true));
    final log = CoreDiagnosticLog(directory);
    addTearDown(log.close);
    const storage = AndroidPublicDownloadStorage();
    storage.startMediaScanLogging(log);
    addTearDown(storage.stopMediaScanLogging);

    Future<void> report(String format, String result) =>
        binding.defaultBinaryMessenger.handlePlatformMessage(
          'dev.bilisail/download_storage',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('mediaScanFinished', {
              'format': format,
              'result': result,
              'path': '/private/folder/video.mp4',
              'uri': 'content://media/external/video/media/123',
            }),
          ),
          null,
        );

    await report('mp4', 'scanned');
    await report('mkv', 'noUri');
    await report('mp4', 'requestFailed');
    await report('mkv', 'timedOut');
    await report('/private/folder/video.mp4', 'scanned');
    await report('mp4', 'content://media/external/video/media/123');
    await log.flush();

    final file = await directory
        .list()
        .where((entry) => entry is File)
        .cast<File>()
        .single;
    final lines = await file.readAsLines();
    final events = lines.map(
      (line) => jsonDecode(line) as Map<String, Object?>,
    );
    expect(
      events.map(
        (e) =>
            (e['event'], e['mediaFormat'], e['mediaScanResult'], e['outcome']),
      ),
      [
        ('downloadMediaScan', 'mp4', 'scanned', 'success'),
        ('downloadMediaScan', 'mkv', 'noUri', 'failed'),
        ('downloadMediaScan', 'mp4', 'requestFailed', 'failed'),
        ('downloadMediaScan', 'mkv', 'timedOut', 'failed'),
      ],
    );
    expect(lines.join(), isNot(contains('/private/folder')));
    expect(lines.join(), isNot(contains('content://')));
  });
}
