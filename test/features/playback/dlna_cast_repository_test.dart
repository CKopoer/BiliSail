import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/data/dlna_cast_repository.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

import '../../support/bilibili_cast_projection.dart';

String _description({
  String base = '',
  String control = '/control',
  String type = 'MediaRenderer',
  String id = 'fixture-tv',
  String? ottVersion,
  String? bilibiliControl,
}) =>
    '''
<root xmlns="urn:schemas-upnp-org:device-1-0">$base<device>
<deviceType>urn:schemas-upnp-org:device:$type:1</deviceType>
<friendlyName>客厅 &amp; 电视</friendlyName><UDN>uuid:$id</UDN>
${ottVersion == null ? '' : '<ottVersion>$ottVersion</ottVersion>'}
<serviceList><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
<controlURL>$control</controlURL></service>
${bilibiliControl == null ? '' : '<service><serviceType>urn:app-bilibili-com:service:NirvanaControl:3</serviceType><controlURL>$bilibiliControl</controlURL></service>'}
</serviceList></device></root>''';

void main() {
  test('only a compatible Nirvana receiver advertises a native seek route', () {
    final location = Uri.parse('http://192.0.2.1:49152/device.xml');
    for (final (version, id, control, compatible) in [
      ('108900', 'tv', '/nirvana', true),
      ('104001', 'tv', '/nirvana', true),
      ('104000', 'tv', '/nirvana', false),
      ('108900', 'tv_sdk', '/nirvana', false),
      ('invalid', 'tv', '/nirvana', false),
      (null, 'tv', '/nirvana', false),
      ('108900', 'tv', null, false),
      ('108900', 'tv', 'http://192.0.2.2/nirvana', false),
    ]) {
      final device = DlnaCastRepository.parseDescription(
        _description(
          id: id,
          ottVersion: version,
          bilibiliControl: control,
          base: '<URLBase>http://192.0.2.1:54321/upnp/</URLBase>',
        ),
        location,
      ).single;
      expect(
        device.nvaEndpoint?.toString(),
        compatible ? 'http://192.0.2.1:54321/nva/projection' : null,
        reason: '$version, $id, $control',
      );
    }
  });

  group('legacy Lebo control URLs', () {
    const transport = '_urn:schemas-upnp-org:service:AVTransport_control';
    const nirvana = '_urn:schemas-upnp-org:service:NirvanaControl_control';
    for (final (name, location, base, expectedBase) in [
      (
        'description root',
        'http://192.0.2.1:49152/device.xml',
        '',
        'http://192.0.2.1:49152/',
      ),
      (
        'description directory',
        'http://192.0.2.1:49152/description/device.xml',
        '',
        'http://192.0.2.1:49152/description/',
      ),
      (
        'advertised URLBase port',
        'http://192.0.2.1:49152/description/device.xml',
        '<URLBase>http://192.0.2.1:54321/</URLBase>',
        'http://192.0.2.1:54321/',
      ),
      (
        'advertised URLBase directory',
        'http://192.0.2.1:49152/description/device.xml',
        '<URLBase>http://192.0.2.1:54321/upnp/</URLBase>',
        'http://192.0.2.1:54321/upnp/',
      ),
      (
        'IPv6 interface scope',
        'http://[fe80::abcd%2517]:49152/device.xml',
        '<URLBase>http://[FE80:0::ABCD]:54321/upnp/</URLBase>',
        'http://[fe80::abcd%2517]:54321/upnp/',
      ),
    ]) {
      test('resolves raw and already relative paths using $name', () {
        for (final prefix in ['', './']) {
          final devices = DlnaCastRepository.parseDescription(
            _description(
              base: base,
              control: '$prefix$transport',
              bilibiliControl: '$prefix$nirvana',
            ),
            Uri.parse(location),
          );
          expect(devices, hasLength(1), reason: 'prefix: $prefix');
          expect(
            devices.single.controlUri.toString(),
            '$expectedBase$transport',
          );
          expect(
            devices.single.bilibiliService?.controlUri.toString(),
            '$expectedBase$nirvana',
          );
        }
      });
    }

    test('standard addresses retain their advertised path and port', () {
      final location = Uri.parse(
        'http://192.0.2.1:49152/description/device.xml',
      );
      for (final (path, expected) in [
        ('control', 'http://192.0.2.1:49152/description/control'),
        ('../control', 'http://192.0.2.1:49152/control'),
        ('/control', 'http://192.0.2.1:49152/control'),
        ('/$transport', 'http://192.0.2.1:49152/$transport'),
        ('http://192.0.2.1:54321/control', 'http://192.0.2.1:54321/control'),
        ('https://192.0.2.1:54321/control', 'https://192.0.2.1:54321/control'),
      ]) {
        final device = DlnaCastRepository.parseDescription(
          _description(control: path),
          location,
        ).single;
        expect(device.controlUri.toString(), expected, reason: path);
      }
    });

    test(
      'compatibility is limited to control paths and keeps URL restrictions',
      () {
        final location = Uri.parse('http://192.0.2.1:49152/device.xml');
        for (final xml in [
          _description(control: 'http://192.0.2.2:49152/$transport'),
          _description(control: 'http://user:pass@192.0.2.1:49152/$transport'),
          _description(control: 'file://192.0.2.1/$transport'),
          _description(control: '$transport#fragment'),
          _description(control: '_other:control'),
          _description(
            base: '<URLBase>http://192.0.2.2/</URLBase>',
            control: transport,
          ),
          _description(
            base: '<URLBase>$transport</URLBase>',
            control: '/control',
          ),
        ]) {
          expect(DlnaCastRepository.parseDescription(xml, location), isEmpty);
        }
      },
    );
  });

  test('TV danmaku switch uses advertised Nirvana endpoint and excludes InstanceID', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final repository = DlnaCastRepository();
    addTearDown(() async {
      repository.dispose();
      await server.close(force: true);
    });
    final device = DlnaCastRepository.parseDescription(
      _description(bilibiliControl: '/bilibili/nirvana'),
      Uri.parse('http://127.0.0.1:${server.port}/device.xml'),
    ).single;
    final switches = <String>[];
    server.listen((request) async {
      expect(request.uri.path, '/bilibili/nirvana');
      expect(
        request.headers.value('soapaction'),
        '"urn:app-bilibili-com:service:NirvanaControl:3#SetDanmakuSwitch"',
      );
      final xml = XmlDocument.parse(await utf8.decoder.bind(request).join());
      final elements = xml.descendants.whereType<XmlElement>();
      expect(elements.where((e) => e.name.local == 'InstanceID'), isEmpty);
      switches.add(
        elements.singleWhere((e) => e.name.local == 'DesiredSwitch').innerText,
      );
      request.response.write(
        '<Envelope><SetDanmakuSwitchResponse/></Envelope>',
      );
      await request.response.close();
    });
    for (final enabled in [true, false]) {
      await repository.setDanmaku(
        device,
        enabled,
        cancellation: RequestCancellation(),
      );
    }
    expect(switches, ['1', '0']);
  });

  test(
    'standard status and seek use AVTransport without vendor commands',
    () async {
      final renderer = await _StatusRenderer.start({
        'GetTransportInfo': '''
<CurrentTransportState>PLAYING</CurrentTransportState>
<CurrentTransportStatus>OK</CurrentTransportStatus>''',
        'GetPositionInfo': '''
<TrackURI>https://cdn.example/media.mp4?sign=a%2Bb&amp;deadline=1</TrackURI>
<TrackDuration>1:02:03.500</TrackDuration>
<RelTime>0:02:12.125</RelTime>
<AbsTime>NOT_IMPLEMENTED</AbsTime>''',
        'GetCurrentTransportActions': '<Actions>Pause, Stop, Seek</Actions>',
        'Seek': '',
      });
      final status = await renderer.repository.readStatus(
        renderer.device,
        cancellation: RequestCancellation(),
      );
      expect(status.transport, CastTransportState.playing);
      expect(
        status.position,
        const Duration(minutes: 2, seconds: 12, milliseconds: 125),
      );
      expect(
        status.duration,
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 500),
      );
      expect(
        status.currentUri,
        Uri.parse('https://cdn.example/media.mp4?sign=a%2Bb&deadline=1'),
      );
      expect(status.canSeek, isTrue);
      await renderer.repository.seek(
        renderer.device,
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 500),
        cancellation: RequestCancellation(),
      );
      expect(renderer.messages['Seek']?.path, '/control');
      expect(renderer.messages['Seek']?.arguments, {
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': '01:02:03',
      });
      expect(
        renderer.messages.entries.every((e) => e.value.path == '/control'),
        isTrue,
      );
    },
  );

  test('optional status failures and missing times leave ordinary controls available', () async {
    final renderer = await _StatusRenderer.start({
      'GetTransportInfo':
          '<CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState>',
      'GetPositionInfo':
          '<RelTime>NOT_IMPLEMENTED</RelTime><AbsTime>00:00:21</AbsTime>'
          '<TrackDuration>1:67:00</TrackDuration><TrackURI>NOT_IMPLEMENTED</TrackURI>',
    });
    final status = await renderer.repository.readStatus(
      renderer.device,
      cancellation: RequestCancellation(),
    );
    expect(status.transport, CastTransportState.paused);
    expect(status.position, const Duration(seconds: 21));
    expect(status.duration, isNull);
    expect(status.currentUri, isNull);
    expect(status.canSeek, isFalse);
    renderer.responses['GetPositionInfo'] =
        '<RelTime>00:00:21</RelTime><TrackDuration>00:01:00</TrackDuration>';
    Future<CastRemoteStatus> read() => renderer.repository.readStatus(
      renderer.device,
      cancellation: RequestCancellation(),
    );
    expect((await read()).canSeek, isTrue);
    renderer.responses['GetCurrentTransportActions'] =
        '<Actions>Stop,Play</Actions>';
    expect((await read()).canSeek, isFalse);
    renderer.responses['GetTransportInfo'] = '''
<CurrentTransportState>STOPPED</CurrentTransportState>
<CurrentTransportStatus>ERROR_OCCURRED</CurrentTransportStatus>''';
    await expectLater(
      renderer.repository.readStatus(
        renderer.device,
        cancellation: RequestCancellation(),
      ),
      throwsA(
        isA<AppFailure>().having(
          (failure) => failure.kind,
          'kind',
          AppFailureKind.playback,
        ),
      ),
    );
  });

  test('a verified standard track with known duration can seek without a remote clock', () async {
    final renderer = await _StatusRenderer.start({
      'GetTransportInfo':
          '<CurrentTransportState>PAUSED_PLAYBACK</CurrentTransportState>',
      'GetPositionInfo': '<TrackURI>https://cdn.example/video.mp4</TrackURI><RelTime>NOT_IMPLEMENTED</RelTime>',
      'Seek': '',
    });
    final uri = Uri.parse('https://cdn.example/video.mp4');
    Future<CastRemoteStatus> read() => renderer.repository.readStatus(
      renderer.device,
      media: CastMedia(
        request: const CastMediaRequest(aid: '1', cid: '2', quality: 80),
        uri: uri,
        duration: const Duration(seconds: 90),
      ),
      cancellation: RequestCancellation(),
    );
    final status = await read();
    expect(status.matchesMedia, isTrue);
    expect(status.position, isNull);
    expect(status.duration, isNull);
    expect(status.canSeek, isTrue);
    await renderer.repository.seek(
      renderer.device,
      const Duration(seconds: 45),
      cancellation: RequestCancellation(),
    );
    expect(
      renderer.requests.where((request) => request == 'Seek'),
      hasLength(1),
    );
    expect(renderer.messages['Seek']?.arguments['Target'], '00:00:45');

    renderer.responses['GetCurrentTransportActions'] =
        '<Actions>Stop,Play</Actions>';
    expect((await read()).canSeek, isFalse);
    renderer.responses.remove('GetCurrentTransportActions');
    renderer.responses['GetPositionInfo'] =
        '<TrackURI>NOT_IMPLEMENTED</TrackURI>';
    final unidentified = await read();
    expect(unidentified.matchesMedia, isNull);
    expect(unidentified.canSeek, isFalse);
    renderer.responses['GetPositionInfo'] =
        '<RelTime>00:00:04</RelTime><TrackDuration>00:01:30</TrackDuration>';
    final timeline = await read();
    expect(timeline.matchesMedia, isNull);
    expect(timeline.canSeek, isTrue);
    renderer.responses['GetPositionInfo'] =
        '<TrackURI>https://cdn.example/other.mp4</TrackURI>'
        '<RelTime>00:00:04</RelTime><TrackDuration>00:01:30</TrackDuration>';
    expect((await read()).canSeek, isFalse);
  });

  test(
    'Nirvana confirms pause, seek, and completion for its active stream',
    () async {
      final uri = Uri.parse(
        'https://cdn.example/video.mp4?sign=a%2Bb&key=one+two&key=%2F&empty=',
      );
      final media = CastMedia(
        request: const CastMediaRequest(aid: '170001', cid: '991', quality: 80),
        uri: uri,
        receiverDanmaku: true,
      );
      final renderer = await _StatusRenderer.start({
        'GetTransportInfo':
            '<CurrentTransportState>PLAYING</CurrentTransportState>',
        'GetPositionInfo':
            '<TrackURI>${XmlText('$uri&_nva_ext_=').toXmlString()}</TrackURI>',
        'GetPlayInfo': '''
<Content>{"aid":"170001","cid":"991","playerStatus":5,"position":1375,"duration":100000,"danmakuStatus":1}</Content>''',
        'Pause': '',
        'Play': '',
        'Seek': '',
      });
      Future<CastRemoteStatus> read() => renderer.repository.readStatus(
        renderer.device,
        media: media,
        cancellation: RequestCancellation(),
      );

      final paused = await read();
      expect(paused.transport, CastTransportState.paused);
      expect(paused.position, const Duration(milliseconds: 1375));
      expect(paused.duration, const Duration(seconds: 100));
      expect(paused.matchesMedia, isTrue);
      expect(paused.currentUri, uri);
      expect(paused.danmakuEnabled, isTrue);
      expect(paused.canSeek, isTrue);
      expect(renderer.messages['GetPlayInfo']?.arguments, {'Params': ''});
      expect(renderer.messages['GetPlayInfo']?.path, '/nirvana');

      for (final command in [CastCommand.pause, CastCommand.play]) {
        await renderer.repository.command(
          renderer.device,
          command,
          cancellation: RequestCancellation(),
        );
      }
      await renderer.repository.seek(
        renderer.device,
        const Duration(seconds: 37),
        cancellation: RequestCancellation(),
      );
      expect(renderer.messages['Pause']?.path, '/control');
      expect(renderer.messages['Pause']?.arguments, {'InstanceID': '0'});
      expect(renderer.messages['Play']?.arguments, {
        'InstanceID': '0',
        'Speed': '1',
      });
      expect(renderer.messages['Seek']?.arguments, {
        'InstanceID': '0',
        'Unit': 'REL_TIME',
        'Target': '00:00:37',
      });

      renderer.responses['GetTransportInfo'] =
          '<CurrentTransportState>NO_MEDIA_PRESENT</CurrentTransportState>';
      renderer.responses['GetPositionInfo'] = '<TrackURI/><TrackDuration>00:00:00</TrackDuration><RelTime>00:00:00</RelTime>';
      renderer.responses['GetPlayInfo'] = '''
<Content>{"aid":"170001","cid":"991","playerStatus":6,"position":100000,"duration":100000}</Content>''';
      final completed = await read();
      expect(completed.transport, CastTransportState.completed);
      expect(completed.explicitlyStopped, isFalse);
      expect(completed.avTransportSlotCleared, isTrue);
      expect(completed.currentUri, isNull);
      expect(completed.matchesMedia, isTrue);
      expect(completed.position, const Duration(seconds: 100));

      renderer.responses['GetPlayInfo'] = '''
<Content>{"cid":"991","playerStatus":7,"position":0,"duration":0}</Content>''';
      final stopped = await read();
      expect(stopped.transport, CastTransportState.stopped);
      expect(stopped.explicitlyStopped, isTrue);
      expect(stopped.avTransportSlotCleared, isTrue);
    },
  );

  test('Nirvana reports a cleared AVTransport slot only with explicit zero times', () async {
    const emptyTrack = '<TrackURI/><TrackDuration>00:00:00</TrackDuration>';
    const zeroClock = '<RelTime>00:00:00</RelTime><AbsTime>00:00:00</AbsTime>';
    final renderer = await _StatusRenderer.start({
      'GetTransportInfo':
          '<CurrentTransportState>NO_MEDIA_PRESENT</CurrentTransportState>',
      'GetPositionInfo': '$emptyTrack$zeroClock',
      'GetPlayInfo': '<Content>{"cid":"991","playerStatus":4,"position":100000,"duration":100000}</Content>',
    });
    final uri = Uri.parse('https://cdn.example/current.mp4');
    Future<CastRemoteStatus> read({bool enhanced = true}) =>
        renderer.repository.readStatus(
          renderer.device,
          media: CastMedia(
            request: const CastMediaRequest(aid: '1', cid: '991', quality: 80),
            uri: uri,
            receiverDanmaku: enhanced,
          ),
          cancellation: RequestCancellation(),
        );

    final beforeUnbinding = await read();
    expect(beforeUnbinding.transport, CastTransportState.playing);
    expect(beforeUnbinding.avTransportSlotCleared, isTrue);
    expect((await read(enhanced: false)).avTransportSlotCleared, isFalse);

    renderer.responses['GetPlayInfo'] = '<Content/>';
    final unbound = await read();
    expect(unbound.transport, CastTransportState.noMedia);
    expect(unbound.matchesMedia, isNull);
    expect(unbound.avTransportSlotCleared, isTrue);

    for (final invalid in [
      '$emptyTrack<RelTime>NOT_IMPLEMENTED</RelTime>',
      '$emptyTrack<RelTime>00:00:00</RelTime><AbsTime>00:00:01</AbsTime>',
      '<TrackURI/><TrackDuration>00:00:01</TrackDuration>$zeroClock',
      '<TrackDuration>00:00:00</TrackDuration>$zeroClock',
      '<TrackURI>NOT_IMPLEMENTED</TrackURI><TrackDuration>00:00:00</TrackDuration>$zeroClock',
      '<TrackURI>$uri</TrackURI><TrackDuration>00:00:00</TrackDuration>$zeroClock',
      '<TrackURI>file:///other.mp4</TrackURI><TrackDuration>00:00:00</TrackDuration>$zeroClock',
      '<TrackURI>https://cdn.example/other.mp4</TrackURI><TrackDuration>00:00:00</TrackDuration>$zeroClock',
    ]) {
      renderer.responses['GetPositionInfo'] = invalid;
      expect((await read()).avTransportSlotCleared, isFalse, reason: invalid);
    }

    renderer.responses.remove('GetPositionInfo');
    expect((await read()).avTransportSlotCleared, isFalse);
    renderer.responses['GetPositionInfo'] = '$emptyTrack$zeroClock';
    renderer.responses['GetPlayInfo'] =
        '<Content>{"cid":"992","playerStatus":7}</Content>';
    final unrelated = await read();
    expect(unrelated.matchesMedia, isFalse);
    expect(unrelated.avTransportSlotCleared, isFalse);

    for (final vendorState in [5, 8]) {
      renderer.responses['GetPlayInfo'] =
          '<Content>{"playerStatus":$vendorState}</Content>';
      final status = await read();
      expect(status.transport, CastTransportState.noMedia);
      expect(status.matchesMedia, isNull);
      expect(status.avTransportSlotCleared, isFalse);
    }

    renderer.responses['GetPlayInfo'] = '<Content/>';
    renderer.responses['GetTransportInfo'] =
        '<CurrentTransportState>STOPPED</CurrentTransportState>';
    expect((await read()).avTransportSlotCleared, isFalse);
  });

  test(
    'Nirvana status is attributable and either read protocol can fall back',
    () async {
      final uri = Uri.parse('https://cdn.example/current.mp4');
      const standardPosition = '''
<TrackURI>https://cdn.example/current.mp4</TrackURI>
<TrackDuration>00:10:00</TrackDuration>
<RelTime>00:09:59</RelTime>''';
      final renderer = await _StatusRenderer.start({
        'GetTransportInfo':
            '<CurrentTransportState>PLAYING</CurrentTransportState>',
        'GetPositionInfo': '''
<TrackURI/>
<TrackDuration>00:10:00</TrackDuration>
<RelTime>00:09:59</RelTime>''',
        'GetCurrentTransportActions': '<Actions>Seek</Actions>',
        'GetPlayInfo': '<Content>{"cid":"991","playerStatus":4}</Content>',
      });
      Future<CastRemoteStatus> read() => renderer.repository.readStatus(
        renderer.device,
        media: CastMedia(
          request: const CastMediaRequest(aid: '1', cid: '991', quality: 80),
          uri: uri,
          receiverDanmaku: true,
        ),
        cancellation: RequestCancellation(),
      );
      final changing = await read();
      expect(changing.cid, '991');
      expect(changing.position, isNull);
      expect(changing.duration, isNull);

      renderer.responses['GetPositionInfo'] = standardPosition;
      final matched = await read();
      expect(matched.position, const Duration(minutes: 9, seconds: 59));
      expect(matched.duration, const Duration(minutes: 10));

      renderer.responses['GetPlayInfo'] = '''
<Content>{"cid":"992","playerStatus":6,"position":100000,"duration":100000,"danmakuStatus":1}</Content>''';
      final unrelated = await read();
      expect(unrelated.matchesMedia, isFalse);
      expect(unrelated.transport, CastTransportState.playing);
      expect(unrelated.danmakuEnabled, isNull);

      renderer.responses.remove('GetPlayInfo');
      final fallback = await read();
      expect(fallback.currentUri, uri);
      expect(fallback.matchesMedia, isTrue);
      expect(fallback.position, const Duration(minutes: 9, seconds: 59));

      renderer.responses.remove('GetTransportInfo');
      renderer.responses.remove('GetPositionInfo');
      renderer.responses['GetPlayInfo'] = '''
<Content>{"cid":"991","playerStatus":5,"position":"37","duration":"95000"}</Content>''';
      final vendor = await read();
      expect(vendor.transport, CastTransportState.paused);
      expect(vendor.matchesMedia, isTrue);
      expect(vendor.position, const Duration(seconds: 37));
      expect(vendor.duration, const Duration(seconds: 95));
    },
  );

  test(
    'Bilibili capability requires an advertised service on the same host',
    () {
      final location = Uri.parse('http://192.168.1.2:9958/bilibili/device.xml');
      final capable = DlnaCastRepository.parseDescription(
        _description(bilibiliControl: 'NirvanaControl/action'),
        location,
      ).single;
      expect(
        capable.bilibiliService?.controlUri.toString(),
        'http://192.168.1.2:9958/bilibili/NirvanaControl/action',
      );
      for (final control in [
        null,
        'http://other.example/nirvana',
        'file:///nirvana',
        '',
      ]) {
        final ordinary = DlnaCastRepository.parseDescription(
          _description(bilibiliControl: control),
          location,
        ).single;
        expect(ordinary.bilibiliService, isNull);
      }
    },
  );

  test(
    'Nirvana recognizes the canonical live room without enabling seek',
    () async {
      final renderer = await _StatusRenderer.start({
        'GetPlayInfo': '''
<Content>{"roomId":"42","playerStatus":4,"position":5000,"duration":60000,"danmakuStatus":1}</Content>''',
        'GetCurrentTransportActions': '<Actions>Seek</Actions>',
      });
      final status = await renderer.repository.readStatus(
        renderer.device,
        media: CastMedia(
          request: const CastMediaRequest.live(roomId: '8', quality: 400),
          roomId: '42',
          receiverDanmaku: true,
          uri: Uri.parse('https://cdn.example/live.m3u8'),
        ),
        cancellation: RequestCancellation(),
      );
      expect(status.matchesMedia, isTrue);
      expect(status.transport, CastTransportState.playing);
      expect(status.danmakuEnabled, isTrue);
      expect(status.canSeek, isFalse);
    },
  );

  for (final request in [
    const CastMediaRequest(
      aid: '170001',
      cid: '99',
      quality: 80,
      position: Duration(seconds: 37),
      speed: 1.5,
      danmakuEnabled: false,
    ),
    const CastMediaRequest(
      episodeId: '123',
      seasonId: '456',
      cid: '789',
      quality: 80,
    ),
    const CastMediaRequest.live(roomId: '42', quality: 400),
  ]) {
    test(
      'Bilibili handoff identifies ${request.isLive ? 'live' : request.episodeId ?? 'UGC'} without credentials',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final repository = DlnaCastRepository();
        addTearDown(() async {
          repository.dispose();
          await server.close(force: true);
        });
        final device = DlnaCastRepository.parseDescription(
          _description(bilibiliControl: '/nirvana'),
          Uri.parse('http://127.0.0.1:${server.port}/device.xml'),
        ).single;
        final bodies = <String>[];
        server.listen((message) async {
          expect(message.headers.value('cookie'), isNull);
          expect(message.headers.value('authorization'), isNull);
          bodies.add(await utf8.decoder.bind(message).join());
          message.response.write(
            '<Envelope><SetAVTransportURIResponse/></Envelope>',
          );
          await message.response.close();
        });
        final signedUri = Uri.parse(
          request.isLive ? 'https://cdn.example/live/index.m3u8' : 'https://cdn.example/video.mp4?sign=a%2Bb&key=one+two&key=%2F&empty=',
        );
        final markedUri =
            '$signedUri${signedUri.hasQuery ? '&' : '?'}_nva_ext_=';
        await repository.setMedia(
          device,
          CastMedia(request: request, uri: signedUri, receiverDanmaku: true),
          '测试 <电视> & 弹幕',
          cancellation: RequestCancellation(),
        );
        final body = XmlDocument.parse(bodies.single);
        String value(XmlDocument xml, String name) => xml.descendants
            .whereType<XmlElement>()
            .singleWhere((n) => n.name.local == name)
            .innerText;
        expect(value(body, 'CurrentURI'), markedUri);
        final metadata = XmlDocument.parse(value(body, 'CurrentURIMetaData'));
        expect(value(metadata, 'title'), '测试 <电视> & 弹幕');
        expect(value(metadata, 'res'), markedUri);
        final payload = decodeCastProjection(
          value(metadata, 'longDescription'),
        );
        expect(
          payload['cid'],
          request.cid == null ? 0 : int.parse(request.cid!),
        );
        expect(
          payload['aid'],
          request.aid == null ? 0 : int.parse(request.aid!),
        );
        expect(
          payload['eid'],
          request.episodeId == null ? 0 : int.parse(request.episodeId!),
        );
        expect(
          payload['sid'],
          request.seasonId == null ? 0 : int.parse(request.seasonId!),
        );
        expect(payload['roomId'], request.isLive ? 42 : null);
        expect(
          payload['ct'],
          request.isLive
              ? 3
              : request.episodeId == null
              ? 0
              : 1,
        );
        expect(payload['seekTs'], request.position.inSeconds);
        expect(payload['userDesireQn'], request.quality);
        expect(payload['userDesireSpeed'], request.speed);
        expect(payload['an'], isFalse);
        expect(payload['io'], request.danmakuEnabled);
        expect(payload['danmakuSwitchSave'], request.danmakuEnabled);
        expect(payload.keys, isNot(anyElement(contains('key'))));
        expect(payload.keys, isNot(anyElement(contains('token'))));
        expect(bodies, hasLength(1));
      },
    );
  }
  test(
    'description resolves relative control URL and rejects foreign endpoints',
    () {
      final location = Uri.parse(
        'http://192.168.1.2:8000/description/device.xml',
      );
      final result = DlnaCastRepository.parseDescription(
        _description(control: '../control'),
        location,
      );
      expect(result.single.name, '客厅 & 电视');
      expect(
        result.single.controlUri.toString(),
        'http://192.168.1.2:8000/control',
      );
      for (final xml in [
        _description(control: 'http://other.example/control'),
        _description(base: '<URLBase>http://other.example/</URLBase>'),
        _description(type: 'MediaServer'),
        '<malformed>',
      ]) {
        expect(DlnaCastRepository.parseDescription(xml, location), isEmpty);
      }
    },
  );
  test('real UDP discovery deduplicates responses and stops at its deadline', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final repository = DlnaCastRepository(
      searchDuration: const Duration(milliseconds: 350),
      discoveryAddress: InternetAddress.loopbackIPv4,
      discoveryPort: udp.port,
    );
    addTearDown(() async {
      repository.dispose();
      udp.close();
      await http.close(force: true);
    });
    http.listen((request) async {
      request.response.write(_description());
      await request.response.close();
    });
    udp.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = udp.receive();
      if (packet == null) return;
      udp.send(
        ascii.encode(
          'HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:${http.port}/device.xml\r\n\r\n',
        ),
        packet.address,
        packet.port,
      );
    });
    final devices = await repository
        .discover(cancellation: RequestCancellation())
        .toList()
        .timeout(const Duration(seconds: 3));
    expect(devices.map((device) => device.id), ['uuid:fixture-tv']);
  });
  test('SOAP reaches a legacy Lebo endpoint with escaped metadata and no credentials or replay', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final repository = DlnaCastRepository();
    addTearDown(() async {
      repository.dispose();
      await server.close(force: true);
    });
    const control = '_urn:schemas-upnp-org:service:AVTransport_control';
    final device = DlnaCastRepository.parseDescription(
      _description(
        base: '<URLBase>http://127.0.0.1:${server.port}/</URLBase>',
        control: control,
      ),
      Uri.parse('http://127.0.0.1:${server.port}/description/device.xml'),
    ).single;
    final actions = <String>[], bodies = <String>[];
    var fail = false;
    server.listen((request) async {
      expect(request.uri.path, '/$control');
      expect(request.headers.value('cookie'), isNull);
      expect(request.headers.value('authorization'), isNull);
      final action = request.headers
          .value('soapaction')!
          .split('#')
          .last
          .replaceAll('"', '');
      actions.add(action);
      bodies.add(await utf8.decoder.bind(request).join());
      request.response.headers.contentType = ContentType('text', 'xml');
      request.response.write(
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
        '${fail ? '<s:Fault/>' : '<u:${action}Response xmlns:u="${device.serviceType}"/>'}'
        '</s:Body></s:Envelope>',
      );
      await request.response.close();
    });
    final uri = Uri.parse('https://cdn.example/video.mp4?sign=a%2Bb&expires=1');
    await repository.setMedia(
      device,
      CastMedia(
        request: const CastMediaRequest(aid: '1', cid: '2', quality: 80),
        uri: uri,
      ),
      '标题 <你好> & TV',
      cancellation: RequestCancellation(),
    );
    await repository.command(
      device,
      CastCommand.play,
      cancellation: RequestCancellation(),
    );
    final document = XmlDocument.parse(bodies.first);
    String value(String name) => document.descendants
        .whereType<XmlElement>()
        .singleWhere((node) => node.name.local == name)
        .innerText;
    expect(value('CurrentURI'), uri.toString());
    expect(bodies.first, isNot(contains('bilibili://')));
    expect(bodies.first, isNot(contains('longDescription')));
    final metadataArgument = document.descendants
        .whereType<XmlElement>()
        .singleWhere((node) => node.name.local == 'CurrentURIMetaData');
    expect(metadataArgument.childElements, isEmpty);
    expect(bodies.first, contains('<CurrentURIMetaData>&lt;DIDL-Lite'));
    final metadata = XmlDocument.parse(metadataArgument.innerText);
    expect(
      metadata.descendants
          .whereType<XmlElement>()
          .singleWhere((node) => node.name.local == 'res')
          .innerText,
      uri.toString(),
    );
    expect(
      metadata.descendants
          .whereType<XmlElement>()
          .singleWhere((node) => node.name.local == 'title')
          .innerText,
      '标题 <你好> & TV',
    );
    fail = true;
    await expectLater(
      repository.command(
        device,
        CastCommand.pause,
        cancellation: RequestCancellation(),
      ),
      throwsA(isA<AppFailure>()),
    );
    expect(actions, ['SetAVTransportURI', 'Play', 'Pause']);
  });
  test(
    'cancelling pending HTTP closes request and returns cancelled',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final arrived = Completer<void>();
      server.listen((request) {
        arrived.complete();
      });
      final repository = DlnaCastRepository();
      addTearDown(() async {
        repository.dispose();
        await server.close(force: true);
      });
      final token = RequestCancellation();
      final result = repository.command(
        CastDevice(
          id: 'tv',
          name: 'tv',
          controlUri: Uri.parse('http://127.0.0.1:${server.port}/control'),
          serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
        ),
        CastCommand.play,
        cancellation: token,
      );
      final check = expectLater(
        result,
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.cancelled,
          ),
        ),
      );
      await arrived.future;
      token.cancel();
      await check;
    },
  );
}

final class _StatusRenderer {
  _StatusRenderer(this.responses, this.device);

  final Map<String, String> responses;
  final CastDevice device;
  final repository = DlnaCastRepository();
  final requests = <String>[];
  final messages = <String, ({String path, Map<String, String> arguments})>{};

  static Future<_StatusRenderer> start(Map<String, String> responses) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final device = DlnaCastRepository.parseDescription(
      _description(bilibiliControl: '/nirvana'),
      Uri.parse('http://127.0.0.1:${server.port}/device.xml'),
    ).single;
    final renderer = _StatusRenderer(responses, device);
    addTearDown(() async {
      renderer.repository.dispose();
      await server.close(force: true);
    });
    server.listen((request) async {
      final xml = XmlDocument.parse(await utf8.decoder.bind(request).join());
      final action = xml.rootElement.childElements.single.childElements.single;
      final name = action.name.local;
      renderer.requests.add(name);
      renderer.messages[name] = (
        path: request.uri.path,
        arguments: {
          for (final argument in action.childElements)
            argument.name.local: argument.innerText,
        },
      );
      final response = responses[name];
      if (response == null) {
        request.response.statusCode = 500;
      } else {
        request.response.write(
          '<Envelope><Body><${name}Response>'
          '$response</${name}Response></Body></Envelope>',
        );
      }
      await request.response.close();
    });
    return renderer;
  }
}
