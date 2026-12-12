import 'dart:convert';
import 'dart:typed_data';

/// Wire subset used by Bilibili's unary RPCs. Int64 values stay in native
/// integers, including negative status codes and the high bit of opaque IDs.
final class ProtoWriter {
  final _output = BytesBuilder();

  void _varint(int value) {
    while ((value & ~0x7f) != 0) {
      _output.addByte((value & 0x7f) | 0x80);
      value = value >>> 7;
    }
    _output.addByte(value);
  }

  void integer(int field, int value) {
    _varint(field << 3);
    _varint(value);
  }

  void bytes(int field, List<int> value) {
    _varint((field << 3) | 2);
    _varint(value.length);
    _output.add(value);
  }

  void string(int field, String value) => bytes(field, utf8.encode(value));
  void message(int field, ProtoWriter value) =>
      bytes(field, value._output.toBytes());
  Uint8List takeBytes() => _output.takeBytes();
}

/// Length-delimited fields are views. Only explicitly requested children are
/// decoded, so unknown subtrees cannot trigger recursive parsing.
final class ProtoMessage {
  ProtoMessage._(this._fields);
  final Map<int, List<Object>> _fields;

  factory ProtoMessage.parse(List<int> data) {
    final input = data is Uint8List ? data : Uint8List.fromList(data);
    var offset = 0;
    Never invalid() => throw const FormatException('Invalid protobuf');
    int varint() {
      var value = 0;
      for (var shift = 0; shift <= 63; shift += 7) {
        if (offset == input.length) invalid();
        final byte = input[offset++];
        if (shift == 63 && byte > 1) invalid();
        value |= (byte & 127) << shift;
        if (byte < 128) return value;
      }
      invalid();
    }

    Uint8List read(int length) {
      if (length < 0 || length > input.length - offset) invalid();
      final start = offset;
      offset += length;
      return Uint8List.sublistView(input, start, offset);
    }

    final fields = <int, List<Object>>{};
    var count = 0;
    while (offset < input.length) {
      final tag = varint();
      if (tag < 8 || tag > 0xffffffff || ++count > 32768) invalid();
      final Object value = switch (tag & 7) {
        0 => varint(),
        1 => ByteData.sublistView(read(8)),
        2 => read(varint()),
        5 => ByteData.sublistView(read(4)),
        _ => invalid(),
      };
      (fields[tag >> 3] ??= []).add(value);
    }
    return ProtoMessage._(fields);
  }

  bool has(int field) => _fields.containsKey(field);
  T _as<T extends Object>(Object value) =>
      value is T ? value : throw const FormatException('Unexpected wire type');
  int integer(int field, {int fallback = 0}) =>
      has(field) ? _as<int>(_fields[field]!.last) : fallback;
  Uint8List bytes(int field) =>
      has(field) ? _as<Uint8List>(_fields[field]!.last) : Uint8List(0);
  String string(int field) => utf8.decode(bytes(field));
  ProtoMessage? message(int field) =>
      has(field) ? ProtoMessage.parse(bytes(field)) : null;
  Iterable<ProtoMessage> messages(int field) sync* {
    for (final value in _fields[field] ?? const <Object>[]) {
      yield ProtoMessage.parse(_as<Uint8List>(value));
    }
  }
}
