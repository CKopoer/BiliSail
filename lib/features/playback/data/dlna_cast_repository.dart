import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/casting.dart';
import 'bilibili_cast_projection.dart';
import 'dlna_network.dart';
import 'nva_control.dart';

/// SSDP discovery and AVTransport control use no account headers or cookies.
final class DlnaCastRepository implements CastDeviceRepository {
  DlnaCastRepository({
    this.searchDuration = const Duration(seconds: 12),
    this.discoveryAddress,
    this.discoveryPort = 1900,
    this.discoveryTransport = const IoDlnaDiscoveryTransport(),
    this.socketConnector = Socket.startConnect,
    this.enableMulticastReception,
  });
  final Duration searchDuration;
  final InternetAddress? discoveryAddress;
  final int discoveryPort;
  final DlnaDiscoveryTransport discoveryTransport;
  final DlnaSocketConnector socketConnector;
  final Future<void> Function(RequestCancellation)? enableMulticastReception;
  final _clients = <HttpClient>{};
  final _nvaLifetime = RequestCancellation();
  final _searches = <RequestCancellation>{};
  final _endpoints = <String, List<_DlnaEndpoint>>{};
  final _preferred = <String, String>{};
  bool _disposed = false;

  @override
  Stream<CastDevice> discover({
    String? address,
    required RequestCancellation cancellation,
  }) {
    final directed = address == null ? null : _castTargetHost(address);
    if (address != null && directed == null) {
      return Stream.error(
        const AppFailure(AppFailureKind.protocol, '请输入有效的 IPv4 或 IPv6 设备地址'),
      );
    }
    final destination = directed?.address ?? discoveryAddress;
    final search = RequestCancellation();
    final detach = cancellation.onCancel(search.cancel);
    final updates = StreamController<CastDevice>();
    final sockets = <DlnaDiscoverySocket>[];
    final subscriptions = <StreamSubscription<Datagram>>[];
    final retries = <Timer>[];
    final locations = <String>{};
    final devices = <String, CastDevice>{};
    final queue = Queue<({Uri uri, DlnaNetworkAddress network})>();
    var activeRequests = 0;
    var workingSockets = 0;
    Timer? timer;
    search.onCancel(() {
      detach();
      timer?.cancel();
      for (final retry in retries) {
        retry.cancel();
      }
      for (final socket in sockets) {
        socket.close();
      }
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
      queue.clear();
      _searches.remove(search);
      unawaited(updates.close());
    });

    void fail(Object error, StackTrace stack) {
      if (search.isCancelled) return;
      updates.addError(error, stack);
      search.cancel();
    }

    void remember(CastDevice device, DlnaNetworkAddress network) {
      final previous = devices[device.id];
      if (previous == null) {
        if (devices.length >= 64) return;
        if (!_endpoints.containsKey(device.id) && _endpoints.length >= 64) {
          _preferred.remove(_endpoints.keys.first);
          _endpoints.remove(_endpoints.keys.first);
        }
        _endpoints[device.id] = [];
      }
      final endpoint = _DlnaEndpoint(device, network);
      final routes = _endpoints[device.id]!;
      if (routes.length < 64 &&
          !routes.any((route) => route.key == endpoint.key)) {
        routes.add(endpoint);
      }
      final upgrade =
          previous == null ||
          (previous.bilibiliService == null &&
              device.bilibiliService != null) ||
          ((previous.bilibiliService != null) ==
                  (device.bilibiliService != null) &&
              DlnaHost.parse(
                    previous.controlUri.host,
                    uriHost: true,
                  )?.address.type ==
                  InternetAddressType.IPv6 &&
              network.address.type == InternetAddressType.IPv4);
      if (upgrade) {
        devices[device.id] = device;
        updates.add(device);
      }
    }

    late void Function() pump;
    Future<void> load(Uri uri, DlnaNetworkAddress network) async {
      try {
        final xml = await _request(uri, search, network: network);
        if (search.isCancelled) return;
        for (final device in parseDescription(xml, uri)) {
          remember(device, network);
        }
      } on AppFailure {
        // An unreachable/malformed endpoint must not stall other interfaces.
      } finally {
        activeRequests--;
        pump();
      }
    }

    pump = () {
      while (!search.isCancelled && activeRequests < 4 && queue.isNotEmpty) {
        final task = queue.removeFirst();
        activeRequests++;
        unawaited(load(task.uri, task.network).catchError(fail));
      }
    };

    void receive(
      Datagram packet,
      DlnaNetworkAddress network, {
      bool announcement = false,
    }) {
      if (search.isCancelled || packet.data.length > 16384) return;
      if (directed != null) {
        final sender = DlnaHost.parse(packet.address.address);
        if (sender == null || !directed.sameAddress(sender)) return;
      }
      final lines = latin1.decode(packet.data).split(RegExp(r'\r?\n'));
      if (announcement
          ? lines.first != 'NOTIFY * HTTP/1.1'
          : !RegExp(r'^HTTP/1\.[01] 200\b').hasMatch(lines.first)) {
        return;
      }
      final headers = <String, String>{};
      for (final line in lines.skip(1)) {
        final separator = line.indexOf(':');
        if (separator > 0) {
          headers[line.substring(0, separator).trim().toLowerCase()] = line
              .substring(separator + 1)
              .trim();
        }
      }
      if (announcement && headers['nts']?.toLowerCase() != 'ssdp:alive') return;
      final uri = network.location(headers['location'] ?? '', packet.address);
      if (uri == null ||
          locations.length >= 64 ||
          !locations.add('${network.key}/$uri')) {
        return;
      }
      queue.add((uri: uri, network: network));
      pump();
    }

    Future<void> listenForAnnouncements(
      List<DlnaNetworkAddress> networks,
    ) async {
      final routed = DlnaNetworkAddress.routed(networks.first.address.type);
      try {
        final socket = await discoveryTransport.listenForAnnouncements(
          networks,
          discoveryPort,
        );
        if (search.isCancelled) {
          socket.close();
          return;
        }
        sockets.add(socket);
        subscriptions.add(
          socket.packets.listen((packet) {
            // A shared wildcard socket does not identify the inbound interface.
            // Use normal routing for routable peers and preserve the scope of
            // link-local IPv6 peers when reading their description and controlling them.
            if (packet.address.type == InternetAddressType.IPv6 &&
                packet.address.isLinkLocal) {
              final zone = DlnaHost.parse(packet.address.address)?.zone;
              final candidates = networks.where(
                (n) =>
                    zone == null ||
                    zone == '${n.interfaceIndex}' ||
                    zone == n.name,
              );
              if (candidates.isEmpty ||
                  candidates.any(
                    (n) => n.interfaceIndex != candidates.first.interfaceIndex,
                  )) {
                return;
              }
              receive(packet, candidates.first, announcement: true);
            } else {
              receive(packet, routed, announcement: true);
            }
          }, onError: (Object _) => socket.close()),
        );
        workingSockets++;
      } on IOException {
        // Port 1900 can already be held exclusively. Active search still works.
      } on OSError {
        // Some socket options report native errors directly.
      } on UnsupportedError {
        // Some platforms or interfaces do not support multicast reception.
      }
    }

    Future<void> open(DlnaNetworkAddress network) async {
      DlnaDiscoverySocket? socket;
      try {
        if (destination != null && destination.type != network.address.type) {
          return;
        }
        final zone = directed?.zone;
        if (zone != null &&
            zone != '${network.interfaceIndex}' &&
            zone != network.name) {
          return;
        }
        socket = await discoveryTransport.bind(network);
        if (search.isCancelled) {
          socket.close();
          return;
        }
        sockets.add(socket);
        var closed = false;
        void close() {
          if (closed) return;
          closed = true;
          socket!.close();
        }

        subscriptions.add(
          socket.packets.listen(
            (packet) => receive(packet, network),
            onError: (Object error, StackTrace stack) {
              if (error is IOException) {
                close();
              } else {
                fail(error, stack);
              }
            },
          ),
        );
        final target = network.scoped(
          destination ??
              InternetAddress(
                network.address.type == InternetAddressType.IPv4
                    ? '239.255.255.250'
                    : 'ff02::c',
              ),
        );
        void send() {
          if (search.isCancelled || closed) return;
          try {
            // Search replies are unicast to this interface's ephemeral port.
            for (final type in const [
              'urn:schemas-upnp-org:device:MediaRenderer:1',
              'urn:schemas-upnp-org:service:AVTransport:1',
              'urn:app-bilibili-com:service:NirvanaControl:3',
            ]) {
              final host = target.type == InternetAddressType.IPv4
                  ? target.address
                  : '[${InternetAddress.fromRawAddress(target.rawAddress).address}]';
              socket!.send(
                ascii.encode(
                  'M-SEARCH * HTTP/1.1\r\nHOST: $host:$discoveryPort\r\n'
                  'MAN: "ssdp:discover"\r\nMX: 3\r\nST: $type\r\n\r\n',
                ),
                target,
                discoveryPort,
              );
            }
          } on IOException {
            close();
          }
        }

        send();
        if (!closed) {
          workingSockets++;
          retries.add(Timer(const Duration(seconds: 1), send));
        }
      } on IOException {
        socket?.close();
      } on OSError {
        socket?.close();
      } on ArgumentError {
        socket?.close();
      } on UnsupportedError {
        socket?.close();
      }
    }

    Future<void> start() async {
      _check(search);
      final List<DlnaNetworkAddress> networks;
      if (directed != null &&
          !(directed.address.type == InternetAddressType.IPv6 &&
              directed.address.isLinkLocal)) {
        networks = [DlnaNetworkAddress.routed(directed.address.type)];
      } else if (destination != null && destination.isLoopback) {
        networks = [DlnaNetworkAddress(destination, 0)];
      } else {
        networks = await discoveryTransport.addresses();
      }
      if (search.isCancelled) return;
      final seen = <String>{};
      if (destination == null && enableMulticastReception != null) {
        unawaited(enableMulticastReception!(search));
      }
      await Future.wait([
        ...networks.where((network) => seen.add(network.key)).map(open),
        if (destination == null)
          for (final family
              in networks.map((network) => network.address.type).toSet())
            listenForAnnouncements(
              networks
                  .where((network) => network.address.type == family)
                  .toList(),
            ),
      ]);
      if (!search.isCancelled && workingSockets == 0) {
        fail(
          const AppFailure(AppFailureKind.network, '无法搜索投屏设备，请检查局域网权限和网络连接'),
          StackTrace.current,
        );
      }
    }

    updates.onListen = () {
      if (search.isCancelled) return;
      _searches.add(search);
      timer = Timer(searchDuration, search.cancel);
      unawaited(
        start().catchError((Object error, StackTrace stack) {
          fail(
            error is IOException
                ? const AppFailure(AppFailureKind.network, '无法读取局域网接口，请检查网络连接')
                : error,
            stack,
          );
        }),
      );
    };
    updates.onCancel = search.cancel;
    return updates.stream;
  }

  static List<CastDevice> parseDescription(String xml, Uri location) {
    try {
      final document = XmlDocument.parse(xml);
      if (document.children.any((node) => node is XmlDoctype)) return const [];
      final baseText = _child(document.rootElement, 'URLBase');
      final base = baseText.isEmpty
          ? location
          : resolveDlnaUri(location, baseText);
      if (base == null || !isDlnaHttpUri(base)) return const [];
      final result = <CastDevice>[];
      for (final device in document.descendants.whereType<XmlElement>().where(
        (node) => node.name.local == 'device',
      )) {
        if (!_child(
          device,
          'deviceType',
        ).startsWith('urn:schemas-upnp-org:device:MediaRenderer:')) {
          continue;
        }
        final services = device.childElements
            .where((node) => node.name.local == 'serviceList')
            .expand((node) => node.childElements)
            .toList();
        CastService? bilibili;
        for (final service in services) {
          final type = _child(service, 'serviceType');
          final path = _child(service, 'controlURL');
          if (!RegExp(
                r'^urn:(app-bilibili-com|schemas-upnp-org):service:NirvanaControl:[1-9][0-9]*$',
              ).hasMatch(type) ||
              path.isEmpty) {
            continue;
          }
          final control = _resolveControlUri(base, path);
          if (control != null) {
            bilibili = CastService(controlUri: control, type: type);
            break;
          }
        }
        for (final service in services) {
          final type = _child(service, 'serviceType');
          final path = _child(service, 'controlURL');
          if (!RegExp(r'^urn:schemas-upnp-org:service:AVTransport:[1-9][0-9]*$')
                  .hasMatch(type) ||
              path.isEmpty) {
            continue;
          }
          final control = _resolveControlUri(base, path);
          if (control == null) continue;
          final name = _child(device, 'friendlyName');
          final udn = _child(device, 'UDN');
          final ottVersion = int.tryParse(_child(device, 'ottVersion'));
          result.add(
            CastDevice(
              id: udn.isEmpty ? control.toString() : udn,
              name: name.isEmpty
                  ? location.host
                  : name.substring(0, name.length.clamp(0, 128)),
              controlUri: control,
              serviceType: type,
              bilibiliService: bilibili,
              nvaEndpoint:
                  bilibili != null &&
                      udn.isNotEmpty &&
                      !udn.endsWith('_sdk') &&
                      ottVersion != null &&
                      ottVersion >= 104001
                  ? base.resolve(nvaProjectionPath)
                  : null,
            ),
          );
          break;
        }
      }
      return result;
    } on FormatException {
      return const [];
    } on XmlException {
      return const [];
    }
  }

  @override
  Future<void> setMedia(
    CastDevice device,
    CastMedia media,
    String title, {
    required RequestCancellation cancellation,
  }) async {
    final enhanced = media.receiverDanmaku;
    if (enhanced && _bilibiliService(device) == null) {
      throw const AppFailure(AppFailureKind.protocol, '投屏设备不支持电视弹幕模式');
    }
    final directUri = media.uri;
    if (directUri == null || !isDlnaHttpUri(directUri)) {
      throw const AppFailure(AppFailureKind.protocol, '未取得可投屏的媒体地址');
    }
    final uri = enhanced ? _nirvanaMediaUri(directUri) : directUri;
    final projection = enhanced ? encodeBilibiliCastProjection(media) : null;
    final metadata = XmlBuilder()
      ..element(
        'DIDL-Lite',
        attributes: {
          'xmlns': 'urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/',
          'xmlns:dc': 'http://purl.org/dc/elements/1.1/',
          'xmlns:upnp': 'urn:schemas-upnp-org:metadata-1-0/upnp/',
        },
        nest: () {},
      );
    final root = metadata.buildDocument().rootElement;
    final item = XmlElement(
      XmlName('item'),
      [
        XmlAttribute(XmlName('id'), '0'),
        XmlAttribute(XmlName('parentID'), '-1'),
        XmlAttribute(XmlName('restricted'), '1'),
      ],
      [
        XmlElement(XmlName('title', 'dc'), [], [XmlText(title)]),
        if (projection != null)
          XmlElement(XmlName('longDescription', 'upnp'), [], [
            XmlText(projection),
          ]),
        XmlElement(XmlName('class', 'upnp'), [], [
          XmlText('object.item.videoItem'),
        ]),
        XmlElement(
          XmlName('res'),
          [
            XmlAttribute(
              XmlName('protocolInfo'),
              'http-get:*:${switch (uri.path.split('.').last.toLowerCase()) {
                'flv' => 'video/x-flv',
                'm3u8' => 'application/vnd.apple.mpegurl',
                _ => 'video/mp4',
              }}:*',
            ),
          ],
          [XmlText(uri.toString())],
        ),
      ],
    );
    root.children.add(item);
    await _action(
      device,
      'SetAVTransportURI',
      {'CurrentURI': uri.toString(), 'CurrentURIMetaData': root.toXmlString()},
      cancellation,
      requiresBilibili: enhanced,
    );
  }

  @override
  Future<void> command(
    CastDevice device,
    CastCommand command, {
    CastMedia? media,
    required RequestCancellation cancellation,
  }) async {
    if (media != null &&
        command != CastCommand.stop &&
        await _controlWithNva(
          device,
          media,
          command == CastCommand.pause
              ? NvaPlaybackCommand.pause
              : NvaPlaybackCommand.resume,
          cancellation,
        )) {
      return;
    }
    await _action(
      device,
      switch (command) {
        CastCommand.play => 'Play',
        CastCommand.pause => 'Pause',
        CastCommand.stop => 'Stop',
      },
      {if (command == CastCommand.play) 'Speed': '1'},
      cancellation,
    );
  }

  @override
  Future<CastRemoteStatus> readStatus(
    CastDevice device, {
    CastMedia? media,
    CastMedia? previousMedia,
    required RequestCancellation cancellation,
  }) async {
    AppFailure? firstFailure;
    Future<XmlElement?> read(
      String action, {
      Map<String, String> arguments = const {},
      CastService? service,
    }) async {
      try {
        return await _action(
          device,
          action,
          arguments,
          cancellation,
          service: service,
        );
      } on AppFailure catch (failure) {
        if (failure.kind == AppFailureKind.cancelled) rethrow;
        firstFailure ??= failure;
        return null;
      }
    }

    final service = media?.receiverDanmaku == true
        ? _bilibiliService(device)
        : null;
    final results = await Future.wait([
      read('GetTransportInfo'),
      read('GetPositionInfo'),
      read('GetCurrentTransportActions'),
      if (service != null)
        read('GetPlayInfo', arguments: const {'Params': ''}, service: service),
    ]);
    _check(cancellation);
    final transport = results[0];
    final position = results[1];
    final vendorStatus = results.length > 3
        ? _projectionStatus(_childOrNull(results[3], 'Content'))
        : const <String, Object?>{};
    final vendorPlayerStatus = _statusInt(vendorStatus['playerStatus']);
    final directUri = media?.uri;
    final trackUri = _childOrNull(position, 'TrackURI');
    final reportedUri = _castStatusUri(trackUri);
    final standardState = _childOrNull(transport, 'CurrentTransportState');
    final trackDuration = _dlnaTime(_childOrNull(position, 'TrackDuration'));
    final relativeTime = _dlnaTime(_childOrNull(position, 'RelTime'));
    final absoluteTime = _dlnaTime(_childOrNull(position, 'AbsTime'));
    final currentUri =
        service != null &&
            directUri != null &&
            reportedUri == _nirvanaMediaUri(directUri)
        ? directUri
        : reportedUri;
    final uriMatches = directUri != null && currentUri != null
        ? directUri == currentUri
        : null;
    final projectionMatches = service != null && media != null
        ? _projectionMatchesMedia(vendorStatus, media)
        : null;
    // The two services publish independently during a same-device handoff.
    // Attribute only the known preceding URI/CID to the retired player.
    final previousUri = previousMedia?.uri;
    final previousTrack =
        previousUri != null &&
        uriMatches == false &&
        (reportedUri == previousUri ||
            reportedUri == _nirvanaMediaUri(previousUri));
    final previousProjection =
        previousMedia != null &&
        projectionMatches == false &&
        _projectionMatchesMedia(vendorStatus, previousMedia) == true;
    final newEpisode = media?.request.cid != previousMedia?.request.cid;
    final useProjection =
        projectionMatches == true &&
        (uriMatches != false || previousTrack && newEpisode);
    if (!useProjection &&
        (previousTrack && (projectionMatches != false || previousProjection) ||
            previousProjection && uriMatches != false)) {
      return const CastRemoteStatus(
        transport: CastTransportState.unknown,
        fromPreviousMedia: true,
        matchesMedia: false,
      );
    }
    final projection = useProjection ? vendorStatus : const <String, Object?>{};
    if (transport == null && position == null && vendorStatus.isEmpty) {
      throw firstFailure ??
          const AppFailure(AppFailureKind.protocol, '设备没有返回可读的投屏状态');
    }
    if (!previousTrack &&
        _childOrNull(transport, 'CurrentTransportStatus') == 'ERROR_OCCURRED') {
      throw const AppFailure(AppFailureKind.playback, '投屏设备报告播放错误');
    }
    final playerStatus = useProjection ? vendorPlayerStatus : null;
    if (playerStatus == 8) {
      throw const AppFailure(AppFailureKind.playback, '投屏设备报告播放错误');
    }
    final transportState = switch (playerStatus) {
      2 || 3 => CastTransportState.transitioning,
      4 => CastTransportState.playing,
      5 => CastTransportState.paused,
      6 => CastTransportState.completed,
      7 => CastTransportState.stopped,
      _ => switch (previousTrack ? null : standardState) {
        'PLAYING' => CastTransportState.playing,
        'PAUSED_PLAYBACK' => CastTransportState.paused,
        'STOPPED' => CastTransportState.stopped,
        'TRANSITIONING' => CastTransportState.transitioning,
        'NO_MEDIA_PRESENT' => CastTransportState.noMedia,
        _ => CastTransportState.unknown,
      },
    };
    final aid = _idFromStatus(projection['aid']);
    final cid = _idFromStatus(projection['cid']);
    final episodeId = _idFromStatus(projection['epId']);
    final seasonId = _idFromStatus(projection['seasonId']);
    // The TV can change parts between the two SOAP replies. If it identifies
    // the new content in GetPlayInfo, fill gaps only when the standard reply
    // names that same stream and the TV confirms playback is active.
    final projectedDuration = _statusInt(projection['duration']);
    final seekable =
        transportState == CastTransportState.playing ||
        transportState == CastTransportState.paused;
    final canUseStandardClock =
        !useProjection || uriMatches == true && seekable;
    final duration = projectedDuration != null && projectedDuration > 0
        ? Duration(milliseconds: projectedDuration)
        : canUseStandardClock
        ? trackDuration
        : null;
    final elapsed =
        _projectionPosition(projection['position']) ??
        (canUseStandardClock ? relativeTime ?? absoluteTime : null);
    final actions = _childOrNull(results[2], 'Actions');
    final seekReported = actions == 'NOT_IMPLEMENTED'
        ? null
        : actions
              ?.split(',')
              .any((action) => action.trim().toLowerCase() == 'seek');
    final matchesMedia = useProjection
        ? true
        : uriMatches == false || projectionMatches == false
        ? false
        : uriMatches ?? projectionMatches;
    final reportedDuration = duration == Duration.zero ? null : duration;
    final seekDuration =
        reportedDuration ?? (matchesMedia == true ? media?.duration : null);
    // Some AVTransport players expose their full timeline but omit TrackURI.
    // That is sufficient for a user-initiated seek, not proof of track identity.
    final hasRemoteTimeline = elapsed != null && reportedDuration != null;
    final hasNvaSeek = useProjection && device.nvaEndpoint != null;
    return CastRemoteStatus(
      transport: transportState,
      position: elapsed,
      duration: reportedDuration,
      currentUri: previousTrack && useProjection
          ? null
          : service != null && uriMatches == false && reportedUri != null
          ? _withoutNirvanaSuffix(reportedUri)
          : currentUri,
      matchesMedia: matchesMedia,
      explicitlyStopped: playerStatus == 7,
      // Nirvana can publish stopped or still report the earlier player state
      // while AVTransport clears the completed track.
      avTransportSlotCleared:
          service != null &&
          media?.request.isLive == false &&
          matchesMedia != false &&
          vendorPlayerStatus != 5 &&
          vendorPlayerStatus != 8 &&
          standardState == 'NO_MEDIA_PRESENT' &&
          trackUri == '' &&
          trackDuration == Duration.zero &&
          (relativeTime ?? absoluteTime) == Duration.zero &&
          (absoluteTime == null || absoluteTime == Duration.zero),
      canSeek:
          media?.request.isLive != true &&
          seekable &&
          matchesMedia != false &&
          (matchesMedia == true || hasRemoteTimeline) &&
          seekDuration != null &&
          seekDuration > Duration.zero &&
          // AVTransport requires Seek but makes GetCurrentTransportActions optional.
          // A renderer can still reject REL_TIME for the specific track.
          (hasNvaSeek || !previousTrack && seekReported != false),
      nvaSeekOnly: hasNvaSeek && (previousTrack || seekReported == false),
      danmakuEnabled: switch (_statusInt(projection['danmakuStatus'])) {
        1 => true,
        0 => false,
        _ => null,
      },
      aid: aid,
      cid: cid,
      episodeId: episodeId,
      seasonId: seasonId,
    );
  }

  @override
  Future<void> seek(
    CastDevice device,
    Duration position, {
    CastMedia? media,
    bool nvaOnly = false,
    required RequestCancellation cancellation,
  }) async {
    if (position.isNegative) {
      throw const AppFailure(AppFailureKind.protocol, '投屏进度无效');
    }
    if (await _controlWithNva(
      device,
      media,
      NvaPlaybackCommand.seek,
      cancellation,
      position: position,
    )) {
      return;
    }
    if (nvaOnly) {
      throw const AppFailure(AppFailureKind.playback, '电视的进度控制通道暂不可用');
    }
    final hours = position.inHours.toString().padLeft(2, '0');
    final minutes = (position.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (position.inSeconds % 60).toString().padLeft(2, '0');
    await _action(device, 'Seek', {
      'Unit': 'REL_TIME',
      'Target': '$hours:$minutes:$seconds',
    }, cancellation);
  }

  Future<bool> _controlWithNva(
    CastDevice device,
    CastMedia? media,
    NvaPlaybackCommand command,
    RequestCancellation cancellation, {
    Duration? position,
  }) async {
    if (media == null || !media.receiverDanmaku || media.request.isLive) {
      return false;
    }
    final route = _orderedEndpoints(device).where((route) {
      final endpoint = route.device.nvaEndpoint;
      return endpoint != null &&
          _bilibiliService(route.device) != null &&
          sameDlnaHost(endpoint, route.device.controlUri);
    }).firstOrNull;
    if (route case _DlnaEndpoint(
      device: CastDevice(nvaEndpoint: final endpoint?),
    )) {
      _check(cancellation);
      final attempt = RequestCancellation();
      final unlink = cancellation.onCancel(attempt.cancel);
      final onDispose = _nvaLifetime.onCancel(attempt.cancel);
      try {
        return await controlWithNva(
          endpoint,
          command,
          position: position,
          deviceId: device.id,
          media: media,
          cancellation: attempt,
          sourceAddress: route.network?.source,
          connect: socketConnector,
        );
      } finally {
        unlink();
        onDispose();
        attempt.cancel();
      }
    }
    return false;
  }

  @override
  Future<void> setDanmaku(
    CastDevice device,
    bool enabled, {
    required RequestCancellation cancellation,
  }) async {
    final service = _bilibiliService(device);
    if (service == null) {
      throw const AppFailure(AppFailureKind.protocol, '投屏设备不支持弹幕控制');
    }
    await _action(
      device,
      'SetDanmakuSwitch',
      {'DesiredSwitch': enabled ? '1' : '0'},
      cancellation,
      service: service,
    );
  }

  List<_DlnaEndpoint> _orderedEndpoints(CastDevice device) {
    final candidates = [...?_endpoints[device.id]];
    if (candidates.isEmpty) candidates.add(_DlnaEndpoint(device, null));
    final preferred = _preferred[device.id];
    candidates.sort((a, b) {
      if (a.key == b.key) return 0;
      if (a.key == preferred) return -1;
      if (b.key == preferred) return 1;
      final a4 =
          DlnaHost.parse(
            a.device.controlUri.host,
            uriHost: true,
          )?.address.type ==
          InternetAddressType.IPv4;
      final b4 =
          DlnaHost.parse(
            b.device.controlUri.host,
            uriHost: true,
          )?.address.type ==
          InternetAddressType.IPv4;
      return a4 == b4
          ? 0
          : a4
          ? -1
          : 1;
    });
    return candidates;
  }

  Future<XmlElement> _action(
    CastDevice device,
    String action,
    Map<String, String> arguments,
    RequestCancellation cancellation, {
    CastService? service,
    bool requiresBilibili = false,
  }) async {
    final elapsed = Stopwatch()..start();
    AppFailure? failure;
    for (final endpoint in _orderedEndpoints(device)) {
      _check(cancellation);
      if (requiresBilibili && _bilibiliService(endpoint.device) == null) {
        continue;
      }
      final targetService = service == null
          ? null
          : _bilibiliService(endpoint.device);
      if (service != null && targetService == null) continue;
      final remaining = const Duration(seconds: 5) - elapsed.elapsed;
      if (remaining <= Duration.zero) break;
      try {
        final response = await _performAction(
          endpoint,
          action,
          arguments,
          cancellation,
          service: targetService,
          timeout: remaining,
        );
        _preferred[device.id] = endpoint.key;
        return response;
      } on _DlnaConnectionFailure catch (error) {
        // Only a failure before a TCP connection exists can try another address.
        // A SOAP request with an uncertain result must never be replayed.
        failure = error.failure;
      }
    }
    throw failure ??
        const AppFailure(AppFailureKind.network, '无法连接投屏设备，请重新搜索后重试');
  }

  Future<XmlElement> _performAction(
    _DlnaEndpoint endpoint,
    String action,
    Map<String, String> arguments,
    RequestCancellation cancellation, {
    CastService? service,
    required Duration timeout,
  }) async {
    final device = endpoint.device;
    final type = service?.type ?? device.serviceType;
    if (!RegExp(r'^urn:schemas-upnp-org:service:AVTransport:[1-9][0-9]*$')
            .hasMatch(type) &&
        !(service != null &&
            RegExp(
              r'^urn:(app-bilibili-com|schemas-upnp-org):service:NirvanaControl:[1-9][0-9]*$',
            ).hasMatch(type))) {
      throw const AppFailure(AppFailureKind.protocol, '投屏设备协议不受支持');
    }
    final builder = XmlBuilder();
    builder.element(
      's:Envelope',
      attributes: {
        'xmlns:s': 'http://schemas.xmlsoap.org/soap/envelope/',
        's:encodingStyle': 'http://schemas.xmlsoap.org/soap/encoding/',
      },
      nest: () => builder.element(
        's:Body',
        nest: () => builder.element(
          'u:$action',
          attributes: {'xmlns:u': type},
          nest: () {
            for (final entry in {
              if (service == null) 'InstanceID': '0',
              ...arguments,
            }.entries) {
              builder.element(entry.key, nest: entry.value);
            }
          },
        ),
      ),
    );
    final xml = await _request(
      service?.controlUri ?? device.controlUri,
      cancellation,
      action: '$type#$action',
      body: builder.buildDocument().toXmlString(),
      network: endpoint.network,
      timeout: timeout,
    );
    try {
      final document = XmlDocument.parse(xml);
      final root = document.rootElement;
      final body = root.childElements
          .where((node) => node.name.local == 'Body')
          .firstOrNull;
      final elements = (body ?? root).childElements;
      final response = elements
          .where((node) => node.name.local == '${action}Response')
          .firstOrNull;
      if (elements.any((node) => node.name.local == 'Fault') ||
          response == null) {
        throw const AppFailure(
          AppFailureKind.playback,
          '设备未接受投屏操作，请在电视上检查播放状态后重试',
        );
      }
      return response;
    } on XmlException {
      throw const AppFailure(AppFailureKind.protocol, '投屏设备返回了无法识别的数据');
    }
  }

  Future<String> _request(
    Uri uri,
    RequestCancellation cancellation, {
    String? action,
    String? body,
    DlnaNetworkAddress? network,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    _check(cancellation);
    if (!isDlnaHttpUri(uri)) {
      throw const AppFailure(AppFailureKind.protocol, '投屏设备地址无效');
    }
    final host = DlnaHost.parse(uri.host, uriHost: true);
    // Scope selects a local interface, not the HTTP Host or TLS peer identity.
    final wireUri = host?.zone == null
        ? uri
        : uri.replace(host: host!.address.address);
    var connected = false;
    var closed = false;
    void Function()? removeTaskCancellation;
    final client = HttpClient()
      ..connectionTimeout = timeout < const Duration(seconds: 3)
          ? timeout
          : const Duration(seconds: 3)
      ..findProxy = (_) => 'DIRECT';
    client.connectionFactory = (url, proxyHost, proxyPort) async {
      _check(cancellation);
      final target = host == null
          ? url.host
          : network?.scoped(host.address) ?? host.socketAddress;
      final task = await socketConnector(
        target,
        url.port,
        sourceAddress: network?.source,
      );
      if (closed) {
        task.cancel();
        throw const SocketException('投屏连接已关闭');
      }
      removeTaskCancellation = cancellation.onCancel(task.cancel);
      return ConnectionTask.fromSocket(
        task.socket.then((socket) {
          if (cancellation.isCancelled || _disposed) {
            socket.destroy();
            _check(cancellation);
          }
          connected = true;
          return socket;
        }),
        task.cancel,
      );
    };
    final removeClientCancellation = cancellation.onCancel(
      () => client.close(force: true),
    );
    _clients.add(client);
    try {
      return await (() async {
        final request = await client.openUrl(
          action == null ? 'GET' : 'POST',
          wireUri,
        );
        request.followRedirects = false;
        if (action != null) {
          request.headers.set('SOAPAction', '"$action"');
          request.headers.contentType = ContentType(
            'text',
            'xml',
            charset: 'utf-8',
          );
          request.add(utf8.encode(body!));
        }
        final response = await request.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 256 * 1024) {
            throw const AppFailure(AppFailureKind.protocol, '投屏设备响应过大');
          }
          bytes.addAll(chunk);
        }
        _check(cancellation);
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw const AppFailure(
            AppFailureKind.playback,
            '投屏设备拒绝了操作，请检查设备状态后重试',
          );
        }
        return utf8.decode(bytes);
      })().timeout(timeout);
    } on TimeoutException {
      _check(cancellation);
      const failure = AppFailure(
        AppFailureKind.timeout,
        '投屏设备响应超时，请检查电视播放状态后重试',
      );
      if (action != null && !connected) throw _DlnaConnectionFailure(failure);
      throw failure;
    } on IOException {
      _check(cancellation);
      const failure = AppFailure(
        AppFailureKind.network,
        '无法连接投屏设备，请确认设备与本机在同一局域网',
      );
      if (action != null && !connected) throw _DlnaConnectionFailure(failure);
      throw failure;
    } on FormatException {
      throw const AppFailure(AppFailureKind.protocol, '投屏设备返回了无法识别的数据');
    } finally {
      closed = true;
      removeTaskCancellation?.call();
      removeClientCancellation();
      client.close(force: true);
      _clients.remove(client);
    }
  }

  void _check(RequestCancellation cancellation) {
    if (cancellation.isCancelled || _disposed) {
      throw const AppFailure(AppFailureKind.cancelled, '投屏操作已取消');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _nvaLifetime.cancel();
    for (final search in _searches.toList()) {
      search.cancel();
    }
    for (final client in _clients.toList()) {
      client.close(force: true);
    }
    _clients.clear();
    _endpoints.clear();
    _preferred.clear();
  }
}

DlnaHost? _castTargetHost(String input) {
  var text = input.trim();
  if (text.startsWith('[') && text.endsWith(']') && text.contains(':')) {
    text = text.substring(1, text.length - 1);
  }
  if (!text.contains(':') &&
      !RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(text)) {
    return null;
  }
  final host = DlnaHost.parse(text);
  if (host == null ||
      host.address.isMulticast ||
      host.address.rawAddress.every((byte) => byte == 0) ||
      host.address.address == '255.255.255.255' ||
      host.zone != null &&
          (host.address.type != InternetAddressType.IPv6 ||
              !host.address.isLinkLocal)) {
    return null;
  }
  return host;
}

final class _DlnaEndpoint {
  const _DlnaEndpoint(this.device, this.network);
  final CastDevice device;
  final DlnaNetworkAddress? network;
  String get key => '${network?.key}/${device.controlUri}';
}

final class _DlnaConnectionFailure implements Exception {
  const _DlnaConnectionFailure(this.failure);
  final AppFailure failure;
}

Uri? _resolveControlUri(Uri base, String path) {
  // Legacy Lebo paths contain a colon in their first segment. Mark them as
  // relative so Uri does not parse the invalid "_urn" prefix as a scheme.
  final relative = path.startsWith('_urn:schemas-upnp-org:service:')
      ? './$path'
      : path;
  return resolveDlnaUri(base, relative);
}

String _child(XmlElement element, String name) =>
    _childOrNull(element, name) ?? '';

String? _childOrNull(XmlElement? element, String name) => element?.childElements
    .where((node) => node.name.local == name)
    .firstOrNull
    ?.innerText
    .trim();

CastService? _bilibiliService(CastDevice device) {
  final service = device.bilibiliService;
  return service != null && sameDlnaHost(service.controlUri, device.controlUri)
      ? service
      : null;
}

final _dlnaTimePattern = RegExp(
  r'^(\d{1,7}):([0-5]\d):([0-5]\d)(?:\.(\d{1,6}))?$',
);

Duration? _dlnaTime(String? value) {
  final parts = value == null ? null : _dlnaTimePattern.firstMatch(value);
  if (parts == null) return null;
  return Duration(
    hours: int.parse(parts[1]!),
    minutes: int.parse(parts[2]!),
    seconds: int.parse(parts[3]!),
    microseconds: int.parse((parts[4] ?? '').padRight(6, '0')),
  );
}

Uri? _castStatusUri(String? value) {
  final uri = value == null ? null : Uri.tryParse(value);
  return uri != null &&
          const {'http', 'https', 'bilibili'}.contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

Uri _nirvanaMediaUri(Uri uri) {
  final query = uri.query;
  if (RegExp(r'(^|&)_nva_ext_(=|&|$)').hasMatch(query)) return uri;
  // The TV removes the marker before opening the media. Keep the CDN's signed
  // query in its original order, including repeated keys and escaped values.
  return uri.replace(query: query.isEmpty ? '_nva_ext_=' : '$query&_nva_ext_=');
}

// Expose the original CDN URI for a stale, previously tagged handoff too.
// Keep identity verification above based on the exact transmitted address.
Uri _withoutNirvanaSuffix(Uri uri) {
  const suffix = '_nva_ext_=';
  if (uri.query == suffix) {
    return Uri.parse(uri.toString().replaceFirst('?$suffix', ''));
  }
  if (!uri.query.endsWith('&$suffix')) return uri;
  return uri.replace(
    query: uri.query.substring(0, uri.query.length - suffix.length - 1),
  );
}

bool? _projectionMatchesMedia(Map<String, Object?> state, CastMedia media) {
  final request = media.request;
  final cid = _idFromStatus(state['cid']);
  if (request.isLive) {
    final expected = media.roomId ?? request.roomId;
    final room = _idFromStatus(state['roomId']) ?? cid;
    return room != null && expected != null ? room == expected : null;
  }
  final aid = _idFromStatus(state['aid']);
  final episode = _idFromStatus(state['epId']);
  final season = _idFromStatus(state['seasonId']);
  final expectedAid = media.aid ?? request.aid;
  if ((cid != null && request.cid != null && cid != request.cid) ||
      (aid != null && expectedAid != null && aid != expectedAid) ||
      (episode != null &&
          request.episodeId != null &&
          episode != request.episodeId) ||
      (season != null &&
          request.seasonId != null &&
          season != request.seasonId)) {
    return false;
  }
  if ((cid != null && cid == request.cid) ||
      (episode != null && episode == request.episodeId)) {
    return true;
  }
  return null;
}

Map<String, Object?> _projectionStatus(String? content) {
  if (content != null && content.isNotEmpty) {
    try {
      final data = jsonDecode(content);
      if (data is Map<String, Object?>) return data;
    } on FormatException {
      // A legacy receiver can respond to AVTransport without GetPlayInfo.
    }
  }
  return const {};
}

int? _statusInt(Object? value) {
  final number = switch (value) {
    final int value => value,
    final String value => int.tryParse(value),
    _ => null,
  };
  return number != null && number >= 0 && number <= 1000000000000
      ? number
      : null;
}

Duration? _projectionPosition(Object? value) {
  final position = _statusInt(value);
  if (position == null) return null;
  // TV 1.9.0 serializes the raw millisecond counter as an integer. The
  // official Android Nirvana client parses legacy string positions as seconds.
  return value is int
      ? Duration(milliseconds: position)
      : Duration(seconds: position);
}

String? _idFromStatus(Object? value) {
  final text = switch (value) {
    int() => '$value',
    String() => value,
    _ => '',
  };
  return RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(text) ? text : null;
}
