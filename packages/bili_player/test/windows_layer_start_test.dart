import 'package:bili_player/src/windows_layer_start.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const video = {
    'track-list/count': '2',
    'track-list/0/type': 'audio',
    'track-list/1/type': 'video',
    'track-list/1/demux-w': '3840',
    'track-list/1/demux-h': '2160',
  };

  Map<String, String> prepare(Map<String, String> tracks, {bool hdr = false}) {
    final options = <String, String>{};
    prepareWindowsLayer(
      read: (key) => tracks[key] ?? '',
      write: (key, value) {
        expect(key, startsWith('file-local-options/'));
        options[key.substring('file-local-options/'.length)] = value;
      },
      hdr: hdr,
    );
    return options;
  }

  test(
    'selects the composition driver last without touching decoder or audio',
    () {
      for (final hdr in [false, true]) {
        final options = prepare(video, hdr: hdr);
        expect(options.keys.last, 'vo');
        expect(options['vo'], 'gpu-next,null');
        expect(options['d3d11-composition-size'], '3840x2160');
        expect(options['d3d11-output-mode'], 'composition');
        expect(options['d3d11-output-format'], hdr ? 'rgb10_a2' : 'bgra8');
        expect(options['d3d11-output-csp'], hdr ? 'auto' : 'srgb');
        expect(options['target-prim'], hdr ? 'bt.2020' : 'bt.709');
        expect(options['target-trc'], hdr ? 'pq' : 'srgb');
        expect(options['treat-srgb-as-power22'], hdr ? isNull : 'no');
        for (final key in [
          'hwdec',
          'vf',
          'ao',
          'aid',
          'video-sync',
          'd3d11va-zero-copy',
        ]) {
          expect(options.containsKey(key), isFalse);
        }
      }
    },
  );

  test('respects PAR and rotation and rejects unusable demux hints', () {
    final rotated = prepare({
      ...video,
      'track-list/1/demux-rotation': '90',
      'track-list/1/demux-par': '0.5',
    });
    expect(rotated['d3d11-composition-size'], '2160x1920');
    for (final field in [
      {'track-list/count': '129'},
      {'track-list/1/albumart': 'yes'},
      {'track-list/1/demux-w': ''},
      {'track-list/1/demux-h': '99999'},
    ]) {
      expect(prepare({...video, ...field}), isEmpty);
    }
  });

  test('a rejected option cannot start an incomplete GPU output', () {
    final writes = <String>[];
    expect(
      () => prepareWindowsLayer(
        read: (key) => video[key] ?? '',
        write: (key, value) {
          writes.add(key);
          if (key.endsWith('/d3d11-composition-size')) {
            throw StateError('unsupported');
          }
        },
        hdr: false,
      ),
      throwsStateError,
    );
    expect(writes, isNot(contains('file-local-options/vo')));
  });
}
