import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/application/casting_controller.dart';
import 'package:bilisail/features/playback/data/dlna_cast_repository.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import '../../support/bilibili_cast_projection.dart';
import '../../support/casting_fakes.dart';

void main() {
  for (final request in [
    const CastMediaRequest(
      aid: '170001',
      cid: '99',
      quality: 80,
      position: Duration(seconds: 37),
      danmakuEnabled: false,
    ),
    const CastMediaRequest(
      episodeId: '123',
      seasonId: '456',
      cid: '789',
      quality: 80,
      position: Duration(seconds: 83),
    ),
    const CastMediaRequest.live(roomId: '42', quality: 400),
  ]) {
    for (final enhanced in [false, true]) {
      test(
        '${enhanced ? 'same-host Nirvana receives a playable URL with danmaku and initial position' : 'ordinary renderer receives an unchanged playable URL'}: ${request.isLive ? 'live' : request.episodeId ?? 'UGC'}',
        () async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final devices = DlnaCastRepository();
          final media = FakeCastMedia();
          final source = ValueNotifier(0);
          var localPauses = 0;
          final actions = <String>[];
          Uri? televisionUri;
          String? metadata;
          var televisionCanLoad = false;
          var televisionInitialDanmaku = false;
          var televisionPosition = 0;
          Map<String, Object?>? projection;
          final controller = CastingController(
            request: request,
            title: '云视听兼容回归',
            mediaRepository: media,
            deviceRepository: devices,
            source: source,
            isCurrent: () => true,
            pauseLocal: () async {
              localPauses++;
            },
            trackLifetime: (_) => () {},
          );
          addTearDown(() async {
            controller.dispose();
            source.dispose();
            await server.close(force: true);
          });
          final device = _renderer(server, enhanced: enhanced);
          server.listen((message) async {
            final xml = XmlDocument.parse(
              await utf8.decoder.bind(message).join(),
            );
            final action = message.headers
                .value('soapaction')!
                .split('#')
                .last
                .replaceAll('"', '');
            if (!action.startsWith('Get')) actions.add(action);
            String value(String name) => xml.descendants
                .whereType<XmlElement>()
                .singleWhere((node) => node.name.local == name)
                .innerText;
            if (action == 'SetAVTransportURI') {
              televisionUri = Uri.parse(value('CurrentURI'));
              metadata = value('CurrentURIMetaData');
              final descriptions = XmlDocument.parse(metadata!).descendants
                  .whereType<XmlElement>()
                  .where((node) => node.name.local == 'longDescription');
              if (descriptions.isNotEmpty) {
                projection = decodeCastProjection(
                  descriptions.single.innerText,
                );
              }
            }
            if (action == 'Play') {
              final content = projection;
              televisionCanLoad =
                  const ['http', 'https'].contains(televisionUri?.scheme) &&
                  (content == null || content['an'] == false);
              if (content != null && content['an'] == false) {
                televisionInitialDanmaku = content['io'] == true;
                final version = content['mv'] as int;
                final seek = int.parse('${content['sk']}');
                televisionPosition = version < 6240000 ? seek ~/ 1000 : seek;
              }
            }
            if (action == 'Seek') {
              expect(value('Unit'), 'REL_TIME');
              final fields = value('Target').split(':').map(num.parse).toList();
              televisionPosition =
                  (fields[0] * 3600 + fields[1] * 60 + fields[2]).toInt();
            }
            message.response.write('<Envelope><${action}Response/></Envelope>');
            await message.response.close();
          });

          await controller.connect(device);

          expect(televisionCanLoad, isTrue);
          expect(media.receiversWithDanmaku, [enhanced]);
          if (enhanced) {
            expect(
              televisionUri.toString(),
              'https://cdn.example/video.mp4?sign=fixture&_nva_ext_=',
            );
            expect(projection?['an'], isFalse);
            expect(televisionPosition, request.position.inSeconds);
            expect(
              televisionInitialDanmaku,
              request.danmakuEnabled,
              reason: 'danmakuSwitchSave does not set the initial isOpen state',
            );
            expect(actions, ['SetAVTransportURI', 'Play', 'SetDanmakuSwitch']);
          } else {
            expect(
              televisionUri.toString(),
              'https://cdn.example/video.mp4?sign=fixture',
            );
            expect(metadata, isNot(contains('longDescription')));
            expect(televisionPosition, request.position.inSeconds);
            expect(actions, [
              'SetAVTransportURI',
              'Play',
              if (request.position > Duration.zero) 'Seek',
            ]);
          }
          expect(localPauses, 1);
          expect(controller.message, isNull);
        },
      );
    }
  }

  test('a cloud TV retains quality, progress, pause and resume across a rendition change', () async {
    final soap = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final nva = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final source = ValueNotifier(0);
    const initial = Duration(minutes: 2);
    const target = Duration(minutes: 10);
    const nearestKeyframe = Duration(milliseconds: 119600);
    var position =
        Duration.zero; // Receiver ignored the metadata start position.
    final seeks = <int>[];
    final media = FakeCastMedia()
      ..quality = 80
      ..qualities = const [
        CastQuality(quality: 80, label: '1080P'),
        CastQuality(quality: 64, label: '720P'),
      ];
    var playerState = 5;
    String? reportedUri, previousUri;
    var reportOldUriOnce = false, reportPreviousPause = false;
    final renditions = <int>[];
    final controls = <String>[];
    final devices = DlnaCastRepository();
    final controller = CastingController(
      request: const CastMediaRequest(
        aid: '170001',
        cid: '99',
        quality: 80,
        position: initial,
      ),
      title: '云视听跳转回归',
      mediaRepository: media,
      deviceRepository: devices,
      source: source,
      isCurrent: () => true,
      pauseLocal: () async {},
      trackLifetime: (_) => () {},
      pollInterval: const Duration(milliseconds: 150),
    );
    addTearDown(() async {
      controller.dispose();
      source.dispose();
      devices.dispose();
      await nva.close();
      await soap.close(force: true);
    });

    final soapWrites = <String>[];
    soap.listen((message) async {
      final xml = XmlDocument.parse(await utf8.decoder.bind(message).join());
      final name =
          xml.rootElement.childElements.single.childElements.single.name.local;
      if (!name.startsWith('Get')) soapWrites.add(name);
      final action = xml.rootElement.childElements.single.childElements.single;
      if (name == 'SetAVTransportURI') {
        previousUri = reportedUri;
        reportedUri = action.getElement('CurrentURI')!.innerText;
        final didl = XmlDocument.parse(
          action.getElement('CurrentURIMetaData')!.innerText,
        );
        final projection = decodeCastProjection(
          didl.descendants
              .whereType<XmlElement>()
              .singleWhere((node) => node.name.local == 'longDescription')
              .innerText,
        );
        renditions.add(projection['qn'] as int);
        expect(projection['seekTs'], initial.inSeconds);
        if (renditions.length > 1) {
          position = nearestKeyframe;
          reportPreviousPause = true;
          playerState = 4;
        }
      }
      var reportedState = playerState;
      if (name == 'GetPlayInfo' && reportPreviousPause) {
        reportedState = 5;
        reportPreviousPause = false;
      }
      var trackUri = reportedUri;
      if (name == 'GetPositionInfo' && reportOldUriOnce) {
        trackUri = previousUri;
        reportOldUriOnce = false;
      }
      final output = switch (name) {
        'GetPositionInfo' =>
          '<TrackURI>${XmlText(trackUri ?? '').toXmlString()}</TrackURI>',
        'GetPlayInfo' =>
          '<Content>${jsonEncode({'cid': '99', 'playerStatus': reportedState, 'duration': 1200000, 'position': position.inMilliseconds})}</Content>',
        'GetTransportInfo' =>
          '<CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState>',
        'GetCurrentTransportActions' => '<Actions>Play,Stop</Actions>',
        _ => '',
      };
      // This receiver acknowledges standard controls without applying them.
      message.response.write(
        '<Envelope><Body><${name}Response>$output</${name}Response></Body></Envelope>',
      );
      await message.response.close();
    });
    final handled = nva.take(5).asyncMap((socket) {
      final command = [
        'Seek',
        'Pause',
        'Seek',
        'Resume',
        'Pause',
      ][controls.length];
      return _serveCloudSeek(
        socket,
        (seconds) {
          seeks.add(seconds);
          position = Duration(seconds: seconds);
        },
        command: command,
        onControl: () {
          controls.add(command);
          if (command == 'Pause') playerState = 5;
          if (command == 'Resume') playerState = 4;
        },
      );
    }).drain<void>();
    await controller.connect(
      _renderer(soap, enhanced: true, nvaPort: nva.port),
    );
    await _waitForStatus(
      controller,
      () => controller.canSeek && controller.confirmedPosition == initial,
    );
    await controller.changeQuality(64);
    expect(controller.quality, 80);
    expect(controller.message, contains('已保留当前画质'));
    expect(renditions, [80]);

    media.quality = 64;
    media.pending = Completer<Uri>()
      ..complete(Uri.parse('https://cdn.example/720.mp4'));
    await controller.changeQuality(64);
    expect(controller.quality, 64);
    await _waitForStatus(
      controller,
      () =>
          !controller.busy &&
          !controller.isAwaitingTransport &&
          !controller.isSeeking &&
          controller.canSeek,
    );
    expect(controller.confirmedPosition, nearestKeyframe);
    reportOldUriOnce = true;
    await _waitForStatus(controller, () => !reportOldUriOnce);
    expect(controller.isCasting, isTrue);
    expect(controller.quality, 64);
    await controller.seek(target);
    await _waitForStatus(
      controller,
      () => !controller.isSeeking && controller.confirmedPosition == target,
    );
    for (final command in [CastCommand.play, CastCommand.pause]) {
      await controller.control(command);
      await _waitForStatus(controller, () => !controller.isAwaitingTransport);
    }
    await handled;
    expect(seeks, [initial.inSeconds, target.inSeconds]);
    expect(position, target);
    expect(controller.transport, CastingTransport.paused);
    expect(soapWrites, [
      'SetAVTransportURI',
      'Play',
      'SetDanmakuSwitch',
      'SetAVTransportURI',
      'Play',
      'SetDanmakuSwitch',
    ]);
    expect(media.calls, 3);
    expect(renditions, [80, 64]);
    expect(controls, ['Seek', 'Pause', 'Seek', 'Resume', 'Pause']);
  });

  test('manual cloud episode switch keeps seeks on the selected player as old status arrives', () async {
    final soap = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final nva = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final source = ValueNotifier(0);
    final media = FakeCastMedia();
    final devices = DlnaCastRepository();
    final controller = CastingController(
      request: const CastMediaRequest(aid: '170001', cid: '99', quality: 80),
      title: '第一集',
      mediaRepository: media,
      deviceRepository: devices,
      source: source,
      isCurrent: () => true,
      pauseLocal: () async {},
      trackLifetime: (_) => () {},
      pollInterval: const Duration(milliseconds: 100),
    );
    addTearDown(() async {
      controller.dispose();
      source.dispose();
      await nva.close();
      await soap.close(force: true);
    });
    var cid = 0;
    var position = 0;
    var reportOldPlayer = false;
    var reportForeignPlayer = false;
    var endedOnSeek = false;
    String? firstUri, currentUri;
    final played = <int>[];
    final writes = <String>[];
    soap.listen((message) async {
      final xml = XmlDocument.parse(await utf8.decoder.bind(message).join());
      final action = xml.rootElement.childElements.single.childElements.single;
      final name = action.name.local;
      if (!name.startsWith('Get')) writes.add(name);
      if (name == 'SetAVTransportURI') {
        currentUri = action.getElement('CurrentURI')!.innerText;
        firstUri ??= currentUri;
        final didl = XmlDocument.parse(
          action.getElement('CurrentURIMetaData')!.innerText,
        );
        final description = didl.descendants
            .whereType<XmlElement>()
            .singleWhere((e) => e.name.local == 'longDescription');
        cid = decodeCastProjection(description.innerText)['cid'] as int;
        position = 2;
      }
      if (name == 'Play') played.add(cid);
      // The cached AVTransport URI can lag behind the actual player.
      final trackUri = reportOldPlayer || reportForeignPlayer
          ? currentUri
          : firstUri;
      final reportedCid = reportForeignPlayer
          ? 101
          : (reportOldPlayer ? 99 : cid);
      final playInfo = {
        'cid': reportedCid,
        'duration': reportOldPlayer ? 60000 : 100000,
        'position': reportOldPlayer ? 60000 : position * 1000,
        'playerStatus': reportOldPlayer || endedOnSeek ? 6 : 4,
      };
      final output = switch (name) {
        'GetPositionInfo' =>
          '<TrackURI>${XmlText(trackUri ?? '').toXmlString()}</TrackURI>',
        'GetCurrentTransportActions' => '<Actions>Play,Stop</Actions>',
        'GetPlayInfo' => '<Content>${jsonEncode(playInfo)}</Content>',
        _ => '',
      };
      message.response.write(
        '<Envelope><${name}Response>$output</${name}Response></Envelope>',
      );
      await message.response.close();
    });
    final seeks = <(int, int)>[];
    final handled = nva
        .take(1)
        .asyncMap(
          (socket) => _serveCloudSeek(socket, (seconds) {
            seeks.add((cid, seconds));
            // Model a receiver that ends playback on a seek into the last 3s.
            endedOnSeek = seconds >= 97;
            position = endedOnSeek ? 100 : seconds;
          }, cid: cid),
        )
        .drain<void>();
    await controller.connect(
      _renderer(soap, enhanced: true, nvaPort: nva.port),
    );
    await _waitForStatus(controller, () => controller.canScrub);
    media.pending = Completer<Uri>()
      ..complete(Uri.https('cdn.example', '/second.mp4'));
    expect(
      await controller.replaceMedia(
        const CastMediaRequest(aid: '170001', cid: '100', quality: 80),
        '第二集',
      ),
      isTrue,
    );
    await _waitForStatus(controller, () => controller.canScrub);
    reportOldPlayer = true;
    final polled = Completer<void>();
    void received() {
      if (!polled.isCompleted) polled.complete();
    }

    controller.addListener(received);
    await polled.future.timeout(const Duration(seconds: 5));
    controller.removeListener(received);
    expect(controller.isCasting, isTrue);
    expect(controller.duration, const Duration(seconds: 100));
    expect(controller.transport, CastingTransport.playing);
    reportOldPlayer = false;
    await controller.seek(const Duration(seconds: 99));
    await handled;
    expect(seeks, [(100, 95)]);
    expect(endedOnSeek, isFalse);
    await _waitForStatus(
      controller,
      () => controller.confirmedPosition == const Duration(seconds: 95),
    );
    for (var second = 96; second <= 99; second++) {
      position = second;
      await _waitForStatus(
        controller,
        () => controller.confirmedPosition == Duration(seconds: second),
      );
      expect(controller.transport, CastingTransport.playing);
    }
    expect(played, [99, 100]);
    expect(writes, [
      'SetAVTransportURI',
      'Play',
      'SetDanmakuSwitch',
      'SetAVTransportURI',
      'Play',
      'SetDanmakuSwitch',
    ]);
    reportForeignPlayer = true;
    await _waitForStatus(controller, () => !controller.isCasting);
  });

  for (final reportEnd in [true, false]) {
    test('cloud TV receives the next list item (reportEnd=$reportEnd)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final devices = DlnaCastRepository();
      final source = ValueNotifier(0);
      const items = [
        CastMediaRequest(aid: '170001', cid: '99', quality: 80),
        CastMediaRequest(aid: '170001', cid: '100', quality: 80),
      ];
      const interval = Duration(milliseconds: 150);
      final played = <int>[];
      final writes = <String>[];
      int? loaded;
      var positionMs = 99700;
      var finished = false;
      var clock = Duration.zero;
      var localPauses = 0;
      final advanced = Completer<bool>();
      late final CastingController controller;
      controller = CastingController(
        request: items.first,
        title: '第一集',
        mediaRepository: FakeCastMedia(),
        deviceRepository: devices,
        source: source,
        isCurrent: () => true,
        pauseLocal: () async {
          localPauses++;
        },
        trackLifetime: (_) => () {},
        pollInterval: interval,
        monotonicNow: () => clock,
        onAdvanceRequested: (current, advance) async {
          if (reportEnd && controller.transport != CastingTransport.ended) {
            return;
          }
          expect(current.cid, items.first.cid);
          expect(
            controller.transport,
            reportEnd ? CastingTransport.ended : CastingTransport.playing,
          );
          advanced.complete(
            await controller.replaceMedia(items.last, '第二集', advance: advance),
          );
        },
      );
      addTearDown(() async {
        controller.dispose();
        source.dispose();
        await server.close(force: true);
      });
      server.listen((message) async {
        final body = XmlDocument.parse(await utf8.decoder.bind(message).join());
        final action =
            body.rootElement.childElements.single.childElements.single;
        final name = action.name.local;
        if (!name.startsWith('Get')) writes.add(name);
        if (name == 'SetAVTransportURI') {
          final didl = XmlDocument.parse(
            action.findElements('CurrentURIMetaData').single.innerText,
          );
          final description = didl.descendants
              .whereType<XmlElement>()
              .singleWhere((node) => node.name.local == 'longDescription');
          loaded = decodeCastProjection(description.innerText)['cid'] as int;
          finished = false;
        } else if (name == 'Play') {
          played.add(loaded!);
        }
        final output = switch (name) {
          'GetTransportInfo' =>
            '<CurrentTransportState>${finished ? 'NO_MEDIA_PRESENT' : 'PLAYING'}</CurrentTransportState>',
          'GetPositionInfo' when finished => '<TrackURI/><RelTime>00:00:00</RelTime><TrackDuration>00:00:00</TrackDuration>',
          'GetPlayInfo' when !finished =>
            '<Content>${jsonEncode({'cid': loaded, 'playerStatus': 4, 'duration': 100000, 'position': positionMs})}</Content>',
          _ => '',
        };
        message.response.write(
          '<Envelope><${name}Response>$output</${name}Response></Envelope>',
        );
        await message.response.close();
      });
      await controller.connect(_renderer(server, enhanced: true));
      await _waitForStatus(
        controller,
        () => controller.confirmedPosition?.inMilliseconds == positionMs,
      );
      clock += interval;
      positionMs += interval.inMilliseconds;
      await _waitForStatus(
        controller,
        () => controller.confirmedPosition?.inMilliseconds == positionMs,
      );
      expect(played, [99]);
      clock += interval;
      finished = reportEnd;
      positionMs = 100000;
      expect(await advanced.future.timeout(const Duration(seconds: 4)), isTrue);
      expect(played, [99, 100]);
      expect(controller.request.cid, items.last.cid);
      expect(controller.title, '第二集');
      expect(localPauses, 1);
      expect(writes, [
        for (final _ in items) ...[
          'SetAVTransportURI',
          'Play',
          'SetDanmakuSwitch',
        ],
      ]);
    });
  }

  for (final (linkAvailable, nvaOnly) in [
    (false, false),
    (false, true),
    (true, false),
  ]) {
    test(
      linkAvailable
          ? 'a lost NVA Seek reply never causes a second seek over DLNA'
          : nvaOnly
          ? 'an explicit AVTransport action list forbids fallback after NVA fails'
          : 'unavailable NVA before Seek falls back to one standard DLNA Seek',
      () async {
        final soap = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final nva = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final devices = DlnaCastRepository();
        addTearDown(() async {
          devices.dispose();
          await nva.close();
          await soap.close(force: true);
        });
        final soapTargets = <String>[];
        soap.listen((message) async {
          final body = XmlDocument.parse(
            await utf8.decoder.bind(message).join(),
          );
          soapTargets.add(body.findAllElements('Target').single.innerText);
          message.response.write('<Envelope><SeekResponse/></Envelope>');
          await message.response.close();
        });
        final nvaTargets = <int>[];
        final handled = nva.first.then((socket) async {
          if (linkAvailable) {
            await _serveCloudSeek(socket, nvaTargets.add, dropSeekReply: true);
          } else {
            socket.destroy();
          }
        });
        final seek = devices.seek(
          _renderer(soap, enhanced: true, nvaPort: nva.port),
          const Duration(minutes: 10),
          nvaOnly: nvaOnly,
          media: const CastMedia(
            request: CastMediaRequest(aid: '170001', cid: '99', quality: 80),
            receiverDanmaku: true,
          ),
          cancellation: RequestCancellation(),
        );
        if (linkAvailable || nvaOnly) {
          await expectLater(seek, throwsA(isA<AppFailure>()));
        } else {
          await seek;
        }
        await handled;
        expect(nvaTargets, linkAvailable ? [600] : isEmpty);
        expect(soapTargets, linkAvailable || nvaOnly ? isEmpty : ['00:10:00']);
      },
    );
  }
}

// This peer decodes the two commands independently of the sender and moves its
// clock only on the NVA Seek, as opposed to acknowledging a SOAP action.
Future<void> _serveCloudSeek(
  Socket socket,
  void Function(int) seek, {
  bool dropSeekReply = false,
  String command = 'Seek',
  int cid = 99,
  void Function()? onControl,
}) async {
  final input = StreamIterator(socket.expand((chunk) => chunk));
  Future<Uint8List> read(int count) async {
    final bytes = Uint8List(count);
    for (var i = 0; i < count; i++) {
      if (!await input.moveNext()) throw StateError('Incomplete NVA message');
      bytes[i] = input.current;
    }
    return bytes;
  }

  try {
    final header = StringBuffer();
    while (!header.toString().endsWith('\r\n\r\n') && header.length < 4096) {
      header.writeCharCode((await read(1)).single);
    }
    final lines = header.toString().split('\r\n');
    expect(lines.first, 'SETUP /nva/projection NVA/1.0');
    final session = lines
        .singleWhere((line) => line.toLowerCase().startsWith('session:'))
        .split(':')
        .last
        .trim();
    socket.write(
      'NVA/1.0 200 OK\r\nUUID: tv\r\nSession: $session\r\nNvaVersion: 1\r\nContent-Length: 0\r\n\r\n',
    );
    await socket.flush();
    for (final name in ['GetPlayInfo', command]) {
      final frame = await read(7);
      expect(frame.first, 0xe0);
      expect(frame[6], 1);
      expect(ascii.decode(await read((await read(1)).single)), 'Command');
      expect(ascii.decode(await read((await read(1)).single)), name);
      final sequence = frame.sublist(2, 6);
      if (name == 'GetPlayInfo') {
        final body = utf8.encode(
          jsonEncode({
            'playState': 5,
            'position': 120000,
            'duration': 1200000,
            'playItem': {'aid': 170001, 'cid': cid, 'contentType': 1},
          }),
        );
        socket.add([
          0xc0,
          1,
          ...sequence,
          ...(ByteData(4)..setUint32(0, body.length)).buffer.asUint8List(),
          ...body,
        ]);
      } else {
        onControl?.call();
        if (name == 'Seek') {
          final length = ByteData.sublistView(await read(4)).getUint32(0);
          final data = jsonDecode(
            utf8.decode(await read(length)),
          ) as Map<String, Object?>;
          seek(data['seekTs'] as int);
        } else {
          expect(frame[1], 2, reason: '$name takes no arguments');
        }
        if (dropSeekReply) return;
        socket.add([0xc0, 0, ...sequence]);
      }
      await socket.flush();
    }
  } finally {
    await input.cancel();
    await socket.close();
  }
}

Future<void> _waitForStatus(
  CastingController controller,
  bool Function() ready,
) async {
  final completion = Completer<void>();
  void check() {
    if (!completion.isCompleted && ready()) completion.complete();
  }

  controller.addListener(check);
  try {
    check();
    await completion.future.timeout(const Duration(seconds: 16));
  } finally {
    controller.removeListener(check);
  }
}

CastDevice _renderer(
  HttpServer server, {
  required bool enhanced,
  int? nvaPort,
}) => DlnaCastRepository.parseDescription(
  '''
<root>${nvaPort == null ? '' : '<URLBase>http://127.0.0.1:$nvaPort/</URLBase>'}<device>
<deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
<friendlyName>我的小电视</friendlyName><UDN>uuid:tv</UDN>
${nvaPort == null ? '' : '<ottVersion>108900</ottVersion>'}
<serviceList>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>http://127.0.0.1:${server.port}/av</controlURL></service>
${enhanced ? '<service><serviceType>urn:app-bilibili-com:service:NirvanaControl:3</serviceType><controlURL>http://127.0.0.1:${server.port}/nirvana</controlURL></service>' : ''}
</serviceList></device></root>''',
  Uri.parse('http://127.0.0.1:${server.port}/device.xml'),
).single;
