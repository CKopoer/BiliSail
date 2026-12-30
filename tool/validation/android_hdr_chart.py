"""Create 4K60 BT.2020 HEVC test patches for the Android HDR page probe."""
from pathlib import Path
import struct
import subprocess
import sys


def pq(nits):
    p = (nits / 10000) ** (2610 / 16384)
    return ((3424 / 4096 + (2413 / 128) * p) / (1 + (2392 / 128) * p)) ** (2523 / 32)


def yuv(r, g, b):
    """Non-constant luminance BT.2020, 10-bit video range."""
    y = .2627 * r + .6780 * g + .0593 * b
    return round(64 + 876 * y), round(512 + 448 * (b - y) / .9407), round(512 + 448 * (r - y) / .7373)


def write(path, levels, high, trc, metadata=''):
    gray = [yuv(x, x, x) for x in levels]
    colors = [yuv(high * r, high * g, high * b) for r, g, b in
              [(1, 0, 0), (0, 1, 0), (0, 0, 1), (0, 1, 1), (1, 0, 1), (1, 1, 0)]]
    black = [yuv(0, 0, 0)]
    # Keep both strips clear of subtitles, controls and the top shade.
    strips = [(black, 560), (gray, 440), (black, 80), (colors, 360), (black, 720)]
    out = bytearray()
    for channel, scale in enumerate((1, 2, 2)):
        for patches, rows in strips:
            run = 3840 // len(patches) // scale
            line = b''.join(struct.pack('<H', patch[channel]) * run for patch in patches)
            out.extend(line * (rows // scale))
    assert len(out) == 3840 * 2160 * 3
    params = ('pools=6:frame-threads=2:keyint=60:min-keyint=60:scenecut=0:repeat-headers=1:'
              f'colorprim=bt2020:colormatrix=bt2020nc:transfer={trc}:log-level=error{metadata}')
    subprocess.run([
        'ffmpeg', '-n', '-v', 'error', '-f', 'rawvideo', '-pix_fmt', 'yuv420p10le',
        '-s', '3840x2160', '-r', '60', '-i', '-', '-vf', 'loop=loop=-1:size=1:start=0',
        '-frames:v', '900', '-c:v', 'libx265', '-preset', 'ultrafast', '-crf', '13',
        '-x265-params', params, '-color_range', 'tv', '-color_primaries', 'bt2020',
        '-color_trc', trc, '-colorspace', 'bt2020nc', '-tag:v', 'hvc1', '-movflags', '+faststart',
        str(path),
    ], input=out, check=True)


if __name__ == '__main__':
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    write(folder / 'chart.mp4', [pq(x) for x in [0, .1, 1, 10, 50, 100, 203, 400, 600, 1000]],
          pq(100), 'smpte2084', ':hdr10=1:master-display=G(8500,39850)B(6550,2300)R(35400,14600)'
          'WP(15635,16450)L(10000000,1):max-cll=1000,400')
    write(folder / 'hlgchart.mp4', [0, .1, .2, .3, .4, .5, .6, .75, .9, 1], .6, 'arib-std-b67')
