import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/data/nva_control.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:flutter_test/flutter_test.dart';

const _deviceId = 'XY01234567890123456789012345678901234';
const _media = CastMedia(
  request: CastMediaRequest(bvid: 'BVfixture', cid: '20', quality: 80),
  aid: '10',
);
const _playing = {
  'playState': 4,
  'playItem': {'aid': 10, 'cid': 20, 'epId': 0, 'roomId': 0, 'seasonId': 0},
};

void main() {
  test(
    'attaches to the current item, parses split frames, and sends one Seek',
    () async {
      final server = await _listen((peer) async {
        await peer.setup(split: true, status: 201);
        expect(await peer.command(), (1, 'GetPlayInfo', null));
        await peer.write([
          ..._header(0xe4, 0, 1),
          ..._header(0xc0, 0, 9),
          ..._push(21, 'OnProgress', {'position': 25, 'duration': 220}),
          ..._reply(1, {..._playing, 'playState': 17}),
        ]);
        expect(await peer.read(6), _header(0xc0, 0, 21));
        _expectSeek(await peer.command());
        await peer.write([
          ..._push(2, 'OnProgress', {'position': 37, 'duration': 220}),
          ..._header(0xc0, 0, 2),
        ]);
        expect(await peer.read(6), _header(0xc0, 0, 2));
        expect(await peer.remaining(), isEmpty);
      });
      expect(await server.seek(), isTrue);
      await server.finished;
    },
  );

  test(
    'a different handshake identity cannot fall back to another write',
    () async {
      final server = await _listen((peer) async {
        await peer.setup(uuid: 'uuid:XY00000000000000000000000000000000000');
        expect(await peer.remaining(), isEmpty);
      });
      await expectLater(
        server.seek(),
        throwsA(_failure(AppFailureKind.playback)),
      );
      await server.finished;
    },
  );

  test('an unverified handshake allows the normal protocol', () async {
    final server = await _listen((peer) async {
      await peer.setup(uuid: null);
      expect(await peer.remaining(), isEmpty);
    });
    expect(await server.seek(), isFalse);
    await server.finished;
  });

  for (final (aid, cid) in [(10, 21), (11, 20)]) {
    test('different active media ($aid/$cid) blocks the write', () async {
      final server = await _listen((peer) async {
        await peer.setup();
        expect(await peer.command(), (1, 'GetPlayInfo', null));
        await peer.write(
          _reply(1, {
            'playState': 4,
            'playItem': {'aid': aid, 'cid': cid},
          }),
        );
        expect(await peer.remaining(), isEmpty);
      });
      await expectLater(
        server.seek(),
        throwsA(_failure(AppFailureKind.playback)),
      );
      await server.finished;
    });
  }

  test(
    'a read-only request rejected by the TV allows the normal protocol',
    () async {
      final server = await _listen((peer) async {
        await peer.setup();
        expect(await peer.command(), (1, 'GetPlayInfo', null));
        await peer.write(_header(0xc0, 0, 1));
        expect(await peer.remaining(), isEmpty);
      });
      expect(await server.seek(), isFalse);
      await server.finished;
    },
  );

  test(
    'receiver error after Seek is surfaced without a second write',
    () async {
      final server = await _listen((peer) async {
        await peer.setup();
        expect(await peer.command(), (1, 'GetPlayInfo', null));
        await peer.write(_reply(1, _playing));
        _expectSeek(await peer.command());
        await peer.write(_reply(2, {'code': 501}));
        expect(await peer.remaining(), isEmpty);
      });
      await expectLater(
        server.seek(),
        throwsA(_failure(AppFailureKind.playback)),
      );
      await server.finished;
    },
  );

  test(
    'an unrelated sequence or progress push cannot acknowledge Seek',
    () async {
      final server = await _listen((peer) async {
        await peer.setup();
        expect(await peer.command(), (1, 'GetPlayInfo', null));
        await peer.write(_reply(1, _playing));
        _expectSeek(await peer.command());
        await peer.write([
          ..._header(0xc0, 0, 3),
          ..._push(2, 'OnProgress', {'position': 37, 'duration': 220}),
        ]);
        expect(await peer.read(6), _header(0xc0, 0, 2));
        expect(await peer.remaining(), isEmpty);
      });
      await expectLater(
        server.seek(timeout: const Duration(milliseconds: 800)),
        throwsA(_failure(AppFailureKind.timeout)),
      );
      await server.finished;
    },
  );

  test(
    'cancelling after Seek closes the socket and preserves cancellation',
    () async {
      final cancellation = RequestCancellation();
      final server = await _listen((peer) async {
        await peer.setup();
        expect(await peer.command(), (1, 'GetPlayInfo', null));
        await peer.write(_reply(1, _playing));
        _expectSeek(await peer.command());
        cancellation.cancel();
        expect(await peer.remaining(), isEmpty);
      });
      await expectLater(
        server.seek(cancellation: cancellation),
        throwsA(_failure(AppFailureKind.cancelled)),
      );
      await server.finished;
    },
  );

  test(
    'connects to a scoped IPv6 endpoint with its designated source address',
    () async {
      final source = InternetAddress('fe80::11%12');
      final accepted = await controlWithNva(
        Uri.parse('http://[fe80::20%2512]:9958/NirvanaControl/action'),
        NvaPlaybackCommand.seek,
        position: const Duration(seconds: 1),
        deviceId: _deviceId,
        media: _media,
        cancellation: RequestCancellation(),
        sourceAddress: source,
        connect: (host, port, {sourceAddress}) async {
          expect((host as InternetAddress).address, 'fe80::20%12');
          expect(sourceAddress, same(source));
          expect(port, 9958);
          throw const SocketException('Fixture connection refused');
        },
      );
      expect(accepted, isFalse);
    },
  );
}

Matcher _failure(AppFailureKind kind) =>
    isA<AppFailure>().having((error) => error.kind, 'kind', kind);

void _expectSeek((int, String, Object?) command) {
  expect((command.$1, command.$2), (2, 'Seek'));
  expect(command.$3, {'seekTs': 37});
}

Future<_TestServer> _listen(Future<void> Function(_Peer) script) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(server.close);
  final finished = server.first.then((socket) async {
    final peer = _Peer(socket);
    try {
      await script(peer);
    } finally {
      socket.destroy();
      await peer.input.cancel();
    }
  });
  return _TestServer(server.port, finished);
}

final class _TestServer {
  const _TestServer(this.port, this.finished);
  final int port;
  final Future<void> finished;

  Future<bool> seek({
    Duration timeout = const Duration(seconds: 4),
    RequestCancellation? cancellation,
  }) => controlWithNva(
    Uri.parse('http://127.0.0.1:$port/NirvanaControl/action'),
    NvaPlaybackCommand.seek,
    position: const Duration(seconds: 37, milliseconds: 900),
    deviceId: 'uuid:$_deviceId',
    media: _media,
    sourceAddress: InternetAddress.loopbackIPv4,
    cancellation: cancellation ?? RequestCancellation(),
    timeout: timeout,
  );
}

final class _Peer {
  _Peer(this.socket) : input = StreamIterator(socket);
  final Socket socket;
  final StreamIterator<Uint8List> input;
  final _received = <int>[];

  Future<List<int>> read(int count) async {
    while (_received.length < count && await input.moveNext()) {
      _received.addAll(input.current);
    }
    expect(_received.length, greaterThanOrEqualTo(count));
    final result = _received.sublist(0, count);
    _received.removeRange(0, count);
    return result;
  }

  Future<List<int>> remaining() async {
    while (await input.moveNext()) {
      _received.addAll(input.current);
    }
    return _received;
  }

  Future<void> write(List<int> bytes) async {
    socket.add(bytes);
    await socket.flush();
  }

  Future<void> setup({
    String? uuid = _deviceId,
    bool split = false,
    int status = 200,
  }) async {
    final bytes = <int>[];
    var ending = 0;
    while (ending != 0x0d0a0d0a) {
      final byte = (await read(1)).single;
      bytes.add(byte);
      ending = ((ending << 8) | byte) & 0xffffffff;
    }
    final request = ascii.decode(bytes);
    expect(request, startsWith('SETUP /nva/projection NVA/1.0\r\n'));
    expect(request, matches(RegExp(r'\r\nUUID: Y[A-Z0-9]{35}\r\n')));
    final session = RegExp(r'\r\nSession: ([0-9a-f-]{36})\r\n')
        .firstMatch(request)
        ?.group(1);
    expect(session, isNotNull);
    final reply = ascii.encode(
      'NVA/1.0 $status OK\r\nSession: $session\r\nnvaversion: 1\r\n'
      '${uuid == null ? '' : 'UUID: $uuid\r\n'}Content-Length: 0\r\n\r\n',
    );
    if (split) await write(reply.sublist(0, 13));
    await write(split ? reply.sublist(13) : reply);
  }

  Future<(int, String, Object?)> command() async {
    final tag = await read(6);
    expect(tag[0], 0xe0);
    expect(await read(9), [1, 7, ...ascii.encode('Command')]);
    final name = ascii.decode(await read((await read(1)).single));
    final payload = tag[1] == 2
        ? null
        : jsonDecode(utf8.decode(await read(_number(await read(4)))));
    return (_number(tag.sublist(2)), name, payload);
  }
}

int _number(List<int> bytes) =>
    ByteData.sublistView(Uint8List.fromList(bytes)).getUint32(0);

List<int> _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

List<int> _header(int type, int flags, int sequence) => [
  type,
  flags,
  ..._uint32(sequence),
];

List<int> _reply(int sequence, Object data) {
  final payload = utf8.encode(jsonEncode(data));
  return [
    ..._header(0xc0, 1, sequence),
    ..._uint32(payload.length),
    ...payload,
  ];
}

List<int> _push(int sequence, String name, Object data) {
  final payload = utf8.encode(jsonEncode(data));
  return [
    ..._header(0xe0, 3, sequence),
    1,
    7,
    ...ascii.encode('Command'),
    name.length,
    ...ascii.encode(name),
    ..._uint32(payload.length),
    ...payload,
  ];
}
