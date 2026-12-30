"""Measure Android layered-page *-bench cases on a 120 Hz Qualcomm phone.

Run with device id, test app pid and output directory. The page emits
LayerPage events to logcat. No account, app installation or settings changes.
"""
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys
import threading
import time

from android_surface_layers import _nodes
from summarize_android_surface import cadence


APP = 'dev.bilisail.bilisail.test'
ACTIVITY = APP + '/dev.bilisail.bilisail.MainActivity'


def targets(tree, layered):
    nodes = _nodes(tree)
    queues = [(name, parent) for name, parent in nodes.values()
              if re.fullmatch(r'\[BBQ\] BiliSail (codec|HDR) video#\d+#\d+', name)]
    if len(queues) != 1:
        raise ValueError('Expected one video buffer queue')
    video, producer = queues[0]
    host = nodes[producer][1]
    if ' SurfaceView[' + ACTIVITY + ']' not in nodes[host][0]:
        raise ValueError('Unexpected video parent')
    front = re.findall(r'\{[0-9a-f]+ SurfaceView\[' + re.escape(ACTIVITY) +
                       r'\]#(\d+) parentId=\d+ relativeParentId=\d+ z=1\}', tree)
    if bool(front) != layered or host in front or len(front) > 1:
        raise ValueError('Unexpected host for selected setting')
    # Traditional hybrid composition renders the overlay into the window.
    # Only use the window in that mode, never as a missing underlay fallback.
    if layered:
        foreground = [name for name, parent in nodes.values()
                      if parent == front[0] and '](BLAST)#' in name]
    else:
        foreground = [name for name, _ in nodes.values()
                      if re.fullmatch(re.escape(ACTIVITY) + r'#\d+', name)]
    if len(foreground) != 1:
        raise ValueError('No unique foreground')
    return video, foreground[0]


def parse_sample(raw):
    stats, video, front = raw.replace('\r', '').split('---\n')
    uptime, proc, gpu = stats.strip().splitlines()
    fields = proc.rsplit(')', 1)[-1].split()
    busy, total = map(int, gpu.split())

    def presented(text):
        return sorted({int(m) for m in re.findall(r'^\d+\s+(\d+)\s+\d+$', text, re.M)
                       if 0 < int(m) < 2**63 - 1})

    return dict(time=float(uptime.split()[0]), ticks=int(fields[11]) + int(fields[12]),
                gpu=[busy, total], video=presented(video), front=presented(front))


def metrics(rows, hz):
    span = rows[-1]['time'] - rows[0]['time']
    if span < 5 or max(b['time'] - a['time'] for a, b in zip(rows, rows[1:])) > .95:
        raise ValueError('Incomplete sampling window')
    result = dict(seconds=span, appCpu=100 * (rows[-1]['ticks'] - rows[0]['ticks']) / hz / span)
    # KGSL keeps returning the same pair until it completes another interval.
    gpu = [b['gpu'] for a, b in zip(rows, rows[1:]) if a['gpu'] != b['gpu']
           and 0 <= b['gpu'][0] <= b['gpu'][1] and b['gpu'][1] > 0]
    if len(gpu) < 3:
        raise ValueError('Missing GPU samples')
    result['gpuIntervals'] = len(gpu)
    result['deviceGpu'] = 100 * sum(b for b, _ in gpu) / sum(t for _, t in gpu)
    for field in ('video', 'front'):
        if any(not row[field] for row in rows):
            raise ValueError('Missing presentation records for ' + field)
        first = rows[0][field][-1]
        if any(not set(a[field]).intersection(b[field]) for a, b in zip(rows, rows[1:])):
            raise ValueError('Discontinuous latency history for ' + field)
        stats = cadence(t for row in rows for t in row[field] if t >= first)
        if not stats or abs(stats['seconds'] - span) > .25:
            raise ValueError('Stale ' + field + ' layer')
        result[field] = stats
    return result


def measure(shell, pid, layered, path):
    def layers():
        return targets(shell('dumpsys SurfaceFlinger --list'), layered)

    video, front = layers()
    hz = int(shell('getconf CLK_TCK').strip())
    command = (f'cat /proc/uptime /proc/{pid}/stat /sys/class/kgsl/kgsl-3d0/gpubusy'
               f'; echo ---; dumpsys SurfaceFlinger --latency {shlex.quote(video)}'
               f'; echo ---; dumpsys SurfaceFlinger --latency {shlex.quote(front)}')
    rows = []
    start = time.monotonic()
    for i in range(13):
        time.sleep(max(0, start + i * .5 - time.monotonic()))
        rows.append(parse_sample(shell(command)))
    path.write_text(json.dumps(dict(hz=hz, layers=[video, front], rows=rows)), encoding='utf8')
    if layers() != (video, front):
        raise ValueError('Layer changed during sampling')
    return metrics(rows, hz)


def hdr_route(row):
    """Check the selected producer independently of the fixture label."""
    if (row.get('layered') is not True or not row.get('videoReady') or
            not row.get('audioReady') or row.get('errors') != 0):
        return None
    if row.get('backend') == 'Android Media3' and row.get('video') == 'video/hevc':
        return 'media3' if row.get('decoder') else None
    if row.get('backend') == 'media_kit / libmpv':
        return {('mediacodec_embed', 'mediacodec'): 'mpv',
                ('gpu-next', 'mediacodec-copy'): 'gpu'}.get((row.get('vo'), row.get('decoder')))
    return None


def check_soak(row, points):
    if (hdr_route(row) != 'mpv' or row.get('transfer') != 'pq' or
            row.get('state') != 'playing' or row.get('quality') != 125):
        raise ValueError('Lost direct HDR playback')
    phase = 'sampled' if len(points) % 2 else 'soak'
    if row['phase'] != f'{phase}-{len(points) // 2}':
        raise ValueError('Missing or repeated checkpoint')
    if points and row['ms'] <= points[-1]['ms']:
        raise ValueError('Playback position stopped advancing')


def main(device, pid, folder):
    if not pid.isdecimal() or int(pid) <= 0:
        raise ValueError('Invalid pid')
    adb = ['adb', '-s', device]

    def shell(command):
        return subprocess.check_output(adb + ['shell', command], timeout=5).decode('utf8', 'replace')

    if shell('pidof ' + APP).strip() != pid:
        raise ValueError('Not the development app')
    folder.mkdir(parents=True, exist_ok=True)
    log = subprocess.Popen(adb + ['logcat', '--pid=' + pid, '-v', 'raw', '-T', '600',
                                  'flutter:I', '*:S'], stdout=subprocess.PIPE,
                           encoding='utf8', errors='replace')
    watchdog = threading.Timer(1000, log.terminate)
    watchdog.start()
    samples = {}
    soak = {}
    try:
        for line in log.stdout:
            if not line.startswith('LayerPage '):
                continue
            event = line.removeprefix('LayerPage ').strip()
            if event.startswith('failed'):
                raise ValueError('Page failed during playback')
            print(event, flush=True)
            if event.startswith('complete '):
                if event != 'complete 0' or not samples or any('error' in s for s in samples.values()):
                    raise ValueError('Incomplete page test')
                if any(len(points) != 22 for points in soak.values()):
                    raise ValueError('Incomplete soak')
                return
            if not event.startswith('{'):
                continue
            row = json.loads(event)
            name = row['case']
            if row['phase'].startswith(('soak-', 'sampled-')):
                points = soak.setdefault(name, [])
                check_soak(row, points)
                points.append(dict(elapsed=time.monotonic(), **row))
                (folder / 'soak.json').write_text(json.dumps(soak, indent=2), encoding='utf8')
            if row['phase'].startswith('switch-'):
                quality = int(row['phase'].split('-')[1])
                if (row.get('quality') != quality or hdr_route(row) != 'mpv' or
                        row.get('transfer') != ('pq' if quality == 125 else 'bt.1886')):
                    raise ValueError('Wrong video output after quality change')
            trial = re.fullmatch(r'([a-z0-9]+)-(mpv|media3|gpu)-bench', name)
            if trial and row['phase'] in ('full', 'measure', 'measured', 'returned'):
                if hdr_route(row) != trial[2] or row.get('transfer') != (
                        'hlg' if trial[1].startswith('hlg') else 'pq'):
                    raise ValueError('Unexpected HDR route or fallback: ' + name)
                # Paused, before the measured window. Never persist a full
                # system dump or capture another foreground app.
                if row['phase'] == 'full':
                    if ACTIVITY not in shell('dumpsys window | grep mCurrentFocus'):
                        raise ValueError('Development player is not foreground')
                    (folder / (name + '.png')).write_bytes(
                        subprocess.check_output(adb + ['exec-out', 'screencap', '-p'], timeout=5))
                    data = shell("dumpsys SurfaceFlinger | grep -E 'BiliSail (codec|HDR) video|numHdrLayers'")
                    (folder / (name + '.hdr')).write_text(data, encoding='utf8')
            if re.fullmatch('soak-[0-9]+', row['phase']):
                name += '-' + row['phase']
            elif row['phase'] != 'measure':
                continue
            if not re.fullmatch('[a-z0-9-]+', name) or name in samples:
                raise ValueError('Invalid or duplicate case')
            try:
                samples[name] = measure(shell, pid, 'compat' not in name, folder / (name + '.json'))
            except (ValueError, KeyError, subprocess.SubprocessError) as error:
                samples[name] = {'error': str(error)}
            (folder / 'metrics.json').write_text(json.dumps(samples, indent=2), encoding='utf8')
        raise ValueError('Log terminated before completion')
    finally:
        watchdog.cancel()
        log.terminate()
        log.wait(timeout=5)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], Path(sys.argv[3]))
