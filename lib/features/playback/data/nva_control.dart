import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/casting.dart';
import 'dlna_network.dart';

const nvaProjectionPath = '/nva/projection';

const _request = 0xe0, _response = 0xc0, _heartbeat = 0xe4;
const _maximumBodyBytes = 64 * 1024;
const _maximumFrames = 64;
final _random = Random.secure();
final _clientId =
    'Y${List.generate(35, (_) => _random.nextInt(36).toRadixString(36)).join().toUpperCase()}';

enum NvaPlaybackCommand {
  seek('Seek'),
  pause('Pause'),
  resume('Resume');

  const NvaPlaybackCommand(this.wireName);
  final String wireName;
}

/// Opens a control link for the current DLNA item and sends one playback command.
/// False means the receiver did not accept or verify the link before the write.
/// Once the command might have reached the receiver, exceptions forbid a second write.
Future<bool> controlWithNva(
  Uri endpoint,
  NvaPlaybackCommand command, {
  Duration? position,
  required String deviceId,
  required CastMedia media,
  required RequestCancellation cancellation,
  InternetAddress? sourceAddress,
  Duration timeout = const Duration(seconds: 4),
  DlnaSocketConnector? connect,
}) async {
  if (cancellation.isCancelled) throw _cancelled;
  final host = DlnaHost.parse(endpoint.host, uriHost: true);
  final receiverId = _normalizeDeviceId(deviceId);
  final cid = _positiveId(media.request.cid);
  if (!isDlnaHttpUri(endpoint) ||
      host == null ||
      receiverId == null ||
      cid == null ||
      media.request.isLive) {
    return false;
  }
  // The receiver multiplies the signed seconds by 1000 in a Java int.
  if (command == NvaPlaybackCommand.seek &&
      (position == null ||
          position.isNegative ||
          position.inSeconds > 2147483)) {
    throw const AppFailure(AppFailureKind.protocol, '投屏进度无效');
  }

  final deadline = _Deadline(timeout, cancellation);
  ConnectionTask<Socket>? connection;
  Socket? socket;
  _NvaInput? input;
  var commandSent = false;
  final detach = cancellation.onCancel(() {
    connection?.cancel();
    socket?.destroy();
  });
  try {
    final DlnaSocketConnector connectTo = connect ?? Socket.startConnect;
    final task = await deadline.wait(
      connectTo(
        host.socketAddress,
        endpoint.port,
        sourceAddress: sourceAddress,
      ).then((task) {
        if (deadline.expired || cancellation.isCancelled) {
          unawaited(
            task.socket.then(
              (socket) => socket.destroy(),
              onError: (Object _) {},
            ),
          );
          task.cancel();
        }
        return task;
      }),
    );
    connection = task;
    final connected = await deadline.wait(task.socket);
    socket = connected;
    deadline.check();
    final peer = DlnaHost.parse(connected.remoteAddress.address);
    if (peer == null || !host.sameAddress(peer)) {
      throw const AppFailure(AppFailureKind.playback, '投屏设备的连接地址已变化');
    }
    final reader = input = _NvaInput(connected, deadline);
    final session = _sessionId();
    final authority = host.address.type == InternetAddressType.IPv6
        ? '[${host.address.address}]:${endpoint.port}'
        : '${host.address.address}:${endpoint.port}';
    connected.add(
      ascii.encode(
        'SETUP $nvaProjectionPath NVA/1.0\r\n'
        'Session: $session\r\n'
        'NvaVersion: 1\r\n'
        'Connection: Keep-Alive\r\n'
        'UUID: $_clientId\r\n'
        'User-Agent: BiliSail/1.0 UPnP/1.0\r\n'
        'Host: $authority\r\n\r\n',
      ),
    );
    await deadline.wait(connected.flush());
    if (!await reader.setup(session: session, receiverId: receiverId)) {
      return false;
    }

    deadline.check();
    connected.add(_command(1, 'GetPlayInfo'));
    await deadline.wait(connected.flush());
    final playInfo = _jsonMap(await reader.reply(1));
    if (!_verifyMedia(playInfo, media, cid)) return false;

    deadline.check();
    commandSent = true;
    connected.add(
      _command(
        2,
        command.wireName,
        position == null ? null : {'seekTs': position.inSeconds},
      ),
    );
    await deadline.wait(connected.flush());
    final reply = await reader.reply(2);
    if (reply.isNotEmpty) {
      final status = _jsonMap(reply);
      if (status == null || _rejected(status)) {
        throw const AppFailure(AppFailureKind.playback, '电视未接受播放控制请求');
      }
    }
    deadline.check();
    return true;
  } catch (error) {
    if (cancellation.isCancelled) throw _cancelled;
    final failure = switch (error) {
      TimeoutException() => const AppFailure(
        AppFailureKind.timeout,
        '电视未应答播放控制请求',
      ),
      IOException() || StateError() => const AppFailure(
        AppFailureKind.network,
        '电视连接中断，无法确认播放控制结果',
      ),
      FormatException() => const AppFailure(
        AppFailureKind.protocol,
        '电视的播放控制应答无法识别',
      ),
      _ => null,
    };
    if (failure == null) rethrow;
    if (!commandSent) return false;
    throw failure;
  } finally {
    detach();
    socket?.destroy();
    if (socket == null) connection?.cancel();
    if (input != null) unawaited(input.cancel());
  }
}

const _cancelled = AppFailure(AppFailureKind.cancelled, '投屏控制已取消');

class _Deadline {
  _Deadline(this.timeout, this.cancellation);

  final Duration timeout;
  final RequestCancellation cancellation;
  final _clock = Stopwatch()..start();
  bool get expired => _clock.elapsed >= timeout;

  void check() {
    if (cancellation.isCancelled) throw _cancelled;
    if (expired) throw TimeoutException('NVA deadline');
  }

  Future<T> wait<T>(Future<T> result) =>
      result.timeout(timeout - _clock.elapsed);
}

String _sessionId() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String? _normalizeDeviceId(String value) {
  final id = value.trim().toLowerCase();
  final bare = id.startsWith('uuid:') ? id.substring(5) : id;
  return bare.isNotEmpty && RegExp(r'^[a-z0-9_-]+$').hasMatch(bare)
      ? bare
      : null;
}

int? _positiveId(Object? value) {
  final number = switch (value) {
    final int value => value,
    final String value => int.tryParse(value),
    _ => null,
  };
  return number != null && number > 0 ? number : null;
}

Map<String, Object?>? _jsonMap(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  final value = jsonDecode(utf8.decode(bytes));
  return value is Map<String, Object?> ? value : null;
}

bool _rejected(Map<String, Object?> response) =>
    response['success'] == false ||
    response['error'] != null ||
    (response['code'] != null &&
        response['code'] != 0 &&
        response['code'] != '0');

bool _verifyMedia(Map<String, Object?>? playInfo, CastMedia media, int cid) {
  if (playInfo == null || _rejected(playInfo)) return false;
  final item = playInfo['playItem'];
  final identity = item is Map<String, Object?> ? item : playInfo;
  final currentCid = _positiveId(identity['cid']);
  final request = media.request;
  final aid = _positiveId(media.aid ?? request.aid);
  final currentAid = _positiveId(identity['aid']);
  final episode = _positiveId(request.episodeId);
  final currentEpisode = _positiveId(identity['epId']);
  final season = _positiveId(request.seasonId);
  final currentSeason = _positiveId(identity['seasonId']);
  if (_positiveId(identity['roomId']) != null ||
      (currentCid != null && currentCid != cid) ||
      (aid != null && currentAid != null && currentAid != aid) ||
      (episode != null &&
          currentEpisode != null &&
          currentEpisode != episode) ||
      (season != null && currentSeason != null && currentSeason != season)) {
    throw const AppFailure(AppFailureKind.playback, '电视正在播放其他内容，本次操作已取消');
  }
  // The NVA playState
  // is the core player's state, separate from the SOAP playerStatus mapping.
  return currentCid == cid;
}

Uint8List _frame(int type, int flags, int sequence) {
  final bytes = ByteData(6)
    ..setUint8(0, type)
    ..setUint8(1, flags)
    ..setUint32(2, sequence);
  return bytes.buffer.asUint8List();
}

Uint8List _command(int sequence, String name, [Map<String, Object?>? data]) {
  final commandName = ascii.encode(name);
  final bytes = BytesBuilder(copy: false)
    ..add(_frame(_request, data == null ? 2 : 3, sequence))
    ..add([
      1,
      7,
      ...ascii.encode('Command'),
      commandName.length,
      ...commandName,
    ]);
  if (data != null) {
    final body = utf8.encode(jsonEncode(data));
    bytes
      ..add((ByteData(4)..setUint32(0, body.length)).buffer.asUint8List())
      ..add(body);
  }
  return bytes.takeBytes();
}

final class _NvaInput {
  _NvaInput(this._socket, this._deadline) : _packets = StreamIterator(_socket);

  final Socket _socket;
  final _Deadline _deadline;
  final StreamIterator<Uint8List> _packets;
  Uint8List _chunk = Uint8List(0);
  int _offset = 0;

  Future<void> cancel() => _packets.cancel();

  Future<Uint8List> _read(int length) async {
    final output = Uint8List(length);
    var copied = 0;
    while (copied < length) {
      _deadline.check();
      if (_offset == _chunk.length) {
        if (!await _deadline.wait(_packets.moveNext())) {
          throw const FormatException('Incomplete NVA response');
        }
        _chunk = _packets.current;
        _offset = 0;
      }
      final count = min(length - copied, _chunk.length - _offset);
      output.setRange(copied, copied + count, _chunk, _offset);
      _offset += count;
      copied += count;
    }
    return output;
  }

  Future<bool> setup({
    required String session,
    required String receiverId,
  }) async {
    final header = <int>[];
    var suffix = 0;
    while (header.length < 4096 && suffix != 0x0d0a0d0a) {
      final byte = (await _read(1)).single;
      header.add(byte);
      suffix = ((suffix << 8) | byte) & 0xffffffff;
    }
    if (suffix != 0x0d0a0d0a) return false;
    final lines = latin1.decode(header).split('\r\n');
    if (!RegExp(r'^NVA/1\.0 20[01](?: |$)').hasMatch(lines.first)) return false;
    final fields = <String, String>{};
    for (final line in lines.skip(1).where((line) => line.isNotEmpty)) {
      final colon = line.indexOf(':');
      if (colon < 1) return false;
      final field = line.substring(0, colon).toLowerCase().trim();
      if (fields.containsKey(field)) return false;
      fields[field] = line.substring(colon + 1).trim();
    }
    if (fields['session'] != session ||
        fields['nvaversion'] != '1' ||
        (fields['content-length'] ?? '0') != '0') {
      return false;
    }
    final declaredId = _normalizeDeviceId(fields['uuid'] ?? '');
    if (declaredId == null) return false;
    if (declaredId != receiverId) {
      throw const AppFailure(AppFailureKind.playback, '电视的投屏设备身份已变化');
    }
    return true;
  }

  Future<Uint8List> reply(int expectedSequence) async {
    for (var i = 0; i < _maximumFrames; i++) {
      final header = ByteData.sublistView(await _read(6));
      final kind = header.getUint8(0);
      final flags = header.getUint8(1);
      final sequence = header.getUint32(2);
      if (kind == _heartbeat && flags == 0) continue;
      if (kind == _request && (flags == 2 || flags == 3)) {
        await _receivePush(flags, sequence);
        continue;
      }
      if (kind != _response || flags > 1) {
        throw const FormatException('Unsupported NVA frame');
      }
      final body = flags == 1 ? await _readBody() : Uint8List(0);
      if (sequence == expectedSequence) return body;
    }
    throw const FormatException('Too many NVA frames');
  }

  Future<void> _receivePush(int flags, int sequence) async {
    final attributeCount = (await _read(1)).single;
    if (attributeCount < 1 || attributeCount > 8) {
      throw const FormatException('Invalid NVA request attributes');
    }
    var hasCommand = false;
    for (var i = 0; i < attributeCount; i++) {
      final key = ascii.decode(await _read((await _read(1)).single));
      final value = await _read((await _read(1)).single);
      if (key == 'Command' && value.isNotEmpty) hasCommand = true;
    }
    if (!hasCommand) throw const FormatException('Missing NVA command');
    if (flags == 3) await _readBody();
    _deadline.check();
    _socket.add(_frame(_response, 0, sequence));
    await _deadline.wait(_socket.flush());
  }

  Future<Uint8List> _readBody() async {
    final length = ByteData.sublistView(await _read(4)).getUint32(0);
    if (length > _maximumBodyBytes) {
      throw const FormatException('NVA message exceeds size limit');
    }
    return _read(length);
  }
}
