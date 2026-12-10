import 'dart:convert';

import '../models.dart';

final class WebChannelDirectory {
  static final uri = Uri.https(
    'api.bilibili.com',
    '/x/kv-frontend/namespace/data',
    {'appKey': '333.1339', 'nscode': '10'},
  );

  static List<({String id, String name})> decode(
    Map<String, Object?> data, {
    required String orderKey,
    required String endpoint,
  }) {
    Never fail() => throw ApiFailure(ApiFailureCategory.protocol, endpoint);

    Map<String, Object?> map(Object? value) =>
        value is Map<String, Object?> ? value : fail();

    Object? json(Object? value) {
      if (value is! String || value.length > 65536) fail();
      try {
        return jsonDecode(value);
      } on FormatException {
        fail();
      }
    }

    int number(Object? value) {
      final number = value is int
          ? value
          : value is String && RegExp(r'^\d+$').hasMatch(value)
          ? int.tryParse(value)
          : null;
      if (number == null || number < 0) fail();
      return number;
    }

    final config = map(data['data']);
    final order = json(config[orderKey]);
    if (order is! List<Object?> || order.length > 128) fail();
    final regions = <({String id, String name})>[];
    final seen = <int>{};
    for (final key in order) {
      if (key is! String || !RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(key)) {
        fail();
      }
      final encoded = config['channel_list.$key'];
      if (encoded == null) continue;
      final region = map(json(encoded));
      // Season channels and special sections have different content endpoints.
      if (number(region['seasonType'] ?? 0) > 0) continue;
      final tid = number(region['tid'] ?? 0);
      if (tid == 0) continue;
      final name = region['name'];
      if (name is! String || name.trim().isEmpty || name.length > 128) fail();
      if (seen.add(tid)) regions.add((id: '$tid', name: name));
    }
    if (regions.isEmpty) fail();
    return List.unmodifiable(regions);
  }
}
