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
  String? bilibiliControl,
}) =>
    '''
<root xmlns="urn:schemas-upnp-org:device-1-0">$base<device>
<deviceType>urn:schemas-upnp-org:device:$type:1</deviceType>
<friendlyName>客厅 &amp; 电视</friendlyName><UDN>uuid:fixture-tv</UDN>
<serviceList><service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
<controlURL>$control</controlURL></service>
${bilibiliControl == null ? '' : '<service><serviceType>urn:app-bilibili-com:service:NirvanaControl:3</serviceType><controlURL>$bilibiliControl</controlURL></service>'}
</serviceList></device></root>''';

void main() {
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
      expect(status.quality, isNull);
      expect(status.qualities, isNull);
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

  test('Nirvana reports actual playback, part and quality before an in-place quality command', () async {
    final metadata = XmlText(
      jsonEncode({
        'playerStatus': 5,
        'aid': '170001',
        'cid': '456',
        'epId': '111',
        'seasonId': '222',
        'danmakuStatus': 0,
        'position': '37',
        'duration': '95000',
        'qn': {
          'currentQn': {'quality': 64},
          'userDesireQn': 80,
          'supportQnList': [
            {'quality': 80, 'description': '1080P & 高清'},
            {'quality': 64, 'displayDesc': '720P'},
            {'quality': 120, 'needVip': true},
            {'quality': 125, 'live_hdr': 1},
          ],
        },
      }),
    ).toXmlString();
    final renderer = await _StatusRenderer.start({
      'GetPlayInfo': '<Content>$metadata</Content>',
      'SwitchQuality': '',
    });
    final status = await renderer.repository.readStatus(
      renderer.device,
      receiverResolves: true,
      cancellation: RequestCancellation(),
    );
    expect(status.transport, CastTransportState.paused);
    expect(status.position, const Duration(seconds: 37));
    expect(status.duration, const Duration(seconds: 95));
    expect(status.aid, '170001');
    expect(status.cid, '456');
    expect(status.episodeId, '111');
    expect(status.seasonId, '222');
    expect(status.danmakuEnabled, isFalse);
    expect(status.quality, 64);
    expect(status.qualities?.map((item) => (item.quality, item.label)), [
      (80, '1080P & 高清'),
      (64, '720P'),
      (120, '120'),
    ]);
    expect(renderer.messages['GetPlayInfo']?.arguments, {'Params': ''});
    await renderer.repository.setQuality(
      renderer.device,
      80,
      cancellation: RequestCancellation(),
    );
    expect(renderer.messages['SwitchQuality']?.path, '/nirvana');
    expect(renderer.messages['SwitchQuality']?.arguments, {'Qn': '80'});
  });

  test(
    'Nirvana part changes keep their clock and identity in one sample',
    () async {
      final renderer = await _StatusRenderer.start({
        'GetTransportInfo':
            '<CurrentTransportState>PLAYING</CurrentTransportState>',
        'GetPositionInfo': '''
<TrackDuration>00:10:00</TrackDuration>
<RelTime>00:09:59</RelTime>''',
        'GetCurrentTransportActions': '<Actions>Seek</Actions>',
        'GetPlayInfo': '<Content>{"cid":"991","playerStatus":4}</Content>',
      });
      Future<CastRemoteStatus> read() => renderer.repository.readStatus(
        renderer.device,
        receiverResolves: true,
        cancellation: RequestCancellation(),
      );
      final changing = await read();
      expect(changing.cid, '991');
      expect(changing.position, isNull);
      expect(changing.duration, isNull);
      expect(changing.canSeek, isFalse);

      renderer.responses['GetPlayInfo'] = '''
<Content>{"cid":"991","playerStatus":4,"position":1375,"duration":100000}</Content>''';
      final ready = await read();
      expect(ready.position, const Duration(milliseconds: 1375));
      expect(ready.duration, const Duration(seconds: 100));
      expect(ready.canSeek, isTrue);

      renderer.responses.remove('GetPlayInfo');
      final fallback = await read();
      expect(fallback.cid, isNull);
      expect(fallback.position, const Duration(minutes: 9, seconds: 59));
    },
  );

  for (final episodeId in [null, '123']) {
    test(
      'direct TV danmaku keeps the signed URI and disables receiver auto-next, ep=$episodeId',
      () async {
        final renderer = await _StatusRenderer.start({
          'SetAVTransportURI': '',
          'GetTransportInfo':
              '<CurrentTransportState>PLAYING</CurrentTransportState>',
          'GetPositionInfo': '''
<TrackDuration>00:10:00</TrackDuration>
<RelTime>00:00:20</RelTime>''',
          'GetCurrentTransportActions': '<Actions>Seek</Actions>',
          'GetPlayInfo': '''
<Content>{"cid":"991","playerStatus":5,"position":1375,"duration":100000,"danmakuStatus":1,"qn":{"currentQn":{"quality":120}}}</Content>''',
        });
        final uri = Uri.parse(
          'https://cdn.example/video.mp4?sign=a%2Bb&deadline=1',
        );
        await renderer.repository.setMedia(
          renderer.device,
          CastMedia(
            request: CastMediaRequest(
              aid: '170001',
              cid: '991',
              episodeId: episodeId,
              seasonId: episodeId == null ? null : '456',
              position: const Duration(seconds: 20),
              quality: 80,
            ),
            quality: 64,
            uri: uri,
            receiverDanmaku: true,
          ),
          '电视弹幕',
          cancellation: RequestCancellation(),
        );
        final arguments = renderer.messages['SetAVTransportURI']!.arguments;
        expect(arguments['CurrentURI'], uri.toString());
        final xml = XmlDocument.parse(arguments['CurrentURIMetaData']!);
        final elements = xml.descendants.whereType<XmlElement>();
        expect(
          elements
              .singleWhere((element) => element.name.local == 'res')
              .innerText,
          uri.toString(),
        );
        final payload = decodeCastProjection(
          elements
              .singleWhere((element) => element.name.local == 'longDescription')
              .innerText,
        );
        expect(payload['an'], isFalse);
        expect(payload['io'], isTrue);
        expect(payload['aid'], 170001);
        expect(payload['cid'], 991);
        expect(payload['epId'], episodeId == null ? 0 : 123);
        expect(payload['ct'], episodeId == null ? 0 : 1);
        expect(payload['qn'], 64);
        expect(payload['seekTs'], 0);

        final status = await renderer.repository.readStatus(
          renderer.device,
          includeReceiverDanmaku: true,
          cancellation: RequestCancellation(),
        );
        expect(status.transport, CastTransportState.playing);
        expect(status.position, const Duration(seconds: 20));
        expect(status.duration, const Duration(minutes: 10));
        expect(status.cid, isNull);
        expect(status.quality, isNull);
        expect(status.danmakuEnabled, isTrue);
        expect(status.canSeek, isTrue);
      },
    );
  }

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
        await repository.setMedia(
          device,
          CastMedia(request: request, receiverResolves: true),
          '测试 <电视> & 弹幕',
          cancellation: RequestCancellation(),
        );
        final body = XmlDocument.parse(bodies.single);
        String value(XmlDocument xml, String name) => xml.descendants
            .whereType<XmlElement>()
            .singleWhere((n) => n.name.local == name)
            .innerText;
        expect(
          value(body, 'CurrentURI'),
          'bilibili://projection?proj_source=bilibili&_nva_ext_=',
        );
        final metadata = XmlDocument.parse(value(body, 'CurrentURIMetaData'));
        expect(value(metadata, 'title'), '测试 <电视> & 弹幕');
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
