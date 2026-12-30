import 'native_video_surface.dart';

// The swapchain remains unattached until the first decoded frame confirms
// the source color and the host accepts the actual DXGI format.
Map<String, String> windowsLayerOptions({required bool hdr}) => {
  'd3d11-output-mode': 'composition',
  'gpu-api': 'd3d11',
  'gpu-context': 'd3d11',
  'd3d11-output-format': hdr ? 'rgb10_a2' : 'bgra8',
  'd3d11-output-csp': hdr ? 'auto' : 'srgb',
  'target-prim': hdr ? 'bt.2020' : 'bt.709',
  'target-trc': hdr ? 'pq' : 'srgb',
  if (!hdr) 'treat-srgb-as-power22': 'no',
  'target-colorspace-hint': 'yes',
};

/// Runs in mpv's on_preloaded hook, after demux and before VO creation.
/// Select the driver last. An incomplete configuration must never open a
/// standalone mpv window. The null fallback lets us recover on the same file.
void prepareWindowsLayer({
  required String Function(String) read,
  required void Function(String, String) write,
  required bool hdr,
}) {
  final size = nativeVideoSurfaceDimensions(read);
  if (size == null) return;
  for (final option in windowsLayerOptions(hdr: hdr).entries) {
    write('file-local-options/${option.key}', option.value);
  }
  write(
    'file-local-options/d3d11-composition-size',
    '${size.width}x${size.height}',
  );
  write('file-local-options/vo', 'gpu-next,null');
}
