"""Summarize the surface probe without treating unavailable native values as zero."""
import argparse
from bisect import bisect_right
import csv
import io
import json
import math
from pathlib import Path
import subprocess


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[math.ceil((len(ordered) - 1) * fraction)] if ordered else None


def cadence(points):
    times = sorted(set(points))
    if len(times) < 2:
        return None
    gaps = [(b - a) / 1e6 for a, b in zip(times, times[1:])]
    span = (times[-1] - times[0]) / 1e9
    return {'fps': len(gaps) / span, 'seconds': span, 'frames': len(times),
            'p95Ms': percentile(gaps, .95), 'p99Ms': percentile(gaps, .99), 'maxMs': max(gaps),
            # 1.5 refresh periods only on a nominal 120 Hz display.
            'over12_5msPercent': 100 * sum(gap > 12.5 for gap in gaps) / len(gaps),
            'over25Ms': sum(gap > 25 for gap in gaps)}


def presented_buffers(gpu, field, start, end):
    # SF --latency returns requested, actual, ready. Samples overlap, and
    # the requested time on the raw decoder layer may be media PTS.
    return sorted({(actual, requested) for row in gpu
                   for requested, actual, _ in row.get(field, [])
                   if start <= actual <= end and 0 < actual < 2**63-1})


def texture_cadence(buffers, acquired, latches):
    # Pair each presented Flutter buffer with its BLAST queue event. Keep
    # the latest texture timestamp change across repeated UI frames, even
    # if the Flutter frame containing the first change was dropped.
    if not buffers or not acquired or not latches:
        return None, None
    points = []
    last = matched = 0
    for actual, requested in buffers:
        index = bisect_right(acquired, requested) - 1
        if index < 0 or requested - acquired[index] > 1_000_000:
            continue
        matched += 1
        frame = bisect_right(latches, acquired[index])
        if frame > last:
            points.append(actual)
            last = frame
    coverage = matched / len(buffers)
    return (cadence(points) if coverage >= .98 else None), coverage


def texture_events(trace, binary, pid, layer):
    # The raster thread acquires a new video texture before it queues
    # the Flutter buffer. Convert trace boottime to SF monotonic time.
    prefix = layer.partition(' ')[0]
    if not prefix or any(char not in '0123456789abcdef' for char in prefix):
        return [], []
    sql = f"""WITH clock AS (SELECT AVG(ts-clock_value) AS ns FROM clock_snapshot WHERE clock_id=3)
SELECT CAST(s.ts-ns AS INT) AS mono, s.name='BiliSail.VideoLatch' AS latch
FROM slice s JOIN thread_track tr ON s.track_id=tr.id
JOIN thread t USING(utid) JOIN process p USING(upid) CROSS JOIN clock
WHERE p.pid={int(pid)} AND t.name LIKE '%.raster'
AND (s.name='BiliSail.VideoLatch' OR
     s.name LIKE 'acquireNextBufferLocked - {prefix} SurfaceView%frame=%')
ORDER BY s.ts;"""
    rows = query_rows(trace, binary, sql, '.texture.sql')
    return tuple([int(row['mono']) for row in rows if row['latch'] == kind] for kind in ('0', '1'))


def query_rows(trace, binary, sql, suffix):
    query = trace.with_suffix(suffix)
    query.write_text(sql, encoding='utf-8')
    result = subprocess.run([str(binary), 'query', '--format', 'csv', '-f', str(query), str(trace)],
                            capture_output=True, text=True, encoding='utf-8', timeout=90, check=True)
    return list(csv.DictReader(io.StringIO(result.stdout)))


def activity_cadence(trace, binary, first, last):
    # Hybrid Composition presents Flutter overlays on the Activity window.
    # Some Android builds have no --latency history for that layer.
    sql = f"""WITH clock AS (SELECT AVG(ts-clock_value) AS ns FROM clock_snapshot WHERE clock_id=3)
SELECT DISTINCT CAST(ts+dur-ns AS INT) AS mono FROM actual_frame_timeline_slice CROSS JOIN clock
WHERE layer_name LIKE 'TX - dev.bilisail.bilisail.test/dev.bilisail.bilisail.MainActivity#%'
AND dur>0 AND present_type IN ('Early Present','On-time Present','Late Present')
AND ts+dur-ns BETWEEN {int(first)} AND {int(last)};"""
    return cadence(int(row['mono']) for row in query_rows(trace, binary, sql, '.activity.sql'))


def cpu_summary(trace, binary, start, end):
    # Count application CPU work via Android UID.
    sql = f"""WITH offset AS (SELECT AVG(ts-clock_value) AS ns FROM clock_snapshot WHERE clock_id=3),
requested AS (SELECT {start['monoUs']}*1000+ns AS first,{end['monoUs']}*1000+ns AS last FROM offset),
available AS (SELECT MIN(ts) AS first,
  MAX(ts+dur) AS last FROM sched WHERE dur>0),
bounds AS (SELECT MAX(r.first,a.first) AS first,MIN(r.last,a.last) AS last FROM requested r,available a)
SELECT p.pid,p.name,SUM(MIN(s.ts+s.dur,b.last)-MAX(s.ts,b.first))/1e6 AS cpu_ms,
  (b.last-b.first)/1e6 AS window_ms
FROM sched s JOIN thread t USING(utid) JOIN process p USING(upid) CROSS JOIN bounds b
WHERE p.uid=(SELECT uid FROM process WHERE pid={start['pid']} LIMIT 1)
AND s.dur>0 AND s.ts<b.last AND s.ts+s.dur>b.first GROUP BY p.upid;
"""
    rows = query_rows(trace, binary, sql, '.surface.sql')
    if not rows:
        raise ValueError(f'No application UID CPU samples: {trace}')
    elapsed_ms = float(rows[0]['window_ms'])
    return {
        'processes': [{'pid': int(row['pid']), 'name': row['name'], 'cpuMs': float(row['cpu_ms'])} for row in rows],
        'cpuPercentOneCore': sum(float(row['cpu_ms']) for row in rows) / elapsed_ms * 100,
        'coveredSeconds': elapsed_ms/1000,
        'coverageFraction': elapsed_ms/((end['monoUs']-start['monoUs'])/1000),
    }


def summarize(folder, binary):
    events = [json.loads(line) for line in (folder / 'events.jsonl').read_text(encoding='utf-8-sig').splitlines() if line]
    failures = [row.get('stage', row['type']) for row in events
                if row['type'] in ('failed', 'case-failed', 'engine-failure')]
    if not events or events[-1]['type'] != 'complete' or failures:
        raise ValueError(f'Incomplete or failed surface probe: {folder} {failures}')
    output = []
    for start in (row for row in events if row['type'] == 'phase-start'):
        stage = start['stage']
        end = next((row for row in events if row['type'] == 'phase-end' and row['stage'] == stage), None)
        if end is None:
            raise ValueError(f'Missing end of phase: {folder} {stage}')
        samples = [row for row in events if row.get('stage') == stage and row['type'] in ('phase-start', 'sample', 'phase-end')]
        metadata = next(row for row in events if row.get('stage') == stage and row['type'] == 'metadata')
        config = next(row['scenario'] for row in events if row.get('stage') == stage and row['type'] == 'stage-config')
        gpu = [json.loads(line) for line in (folder / f'{stage}.gpu.jsonl').read_text().splitlines() if line]
        # KGSL can return the same rolling counter twice within a second.
        valid_gpu = [row for i, row in enumerate(gpu) if row.get('totalUs', 0) > 0
                     and (not i or any(row[key] != gpu[i-1].get(key) for key in ('busyUs', 'totalUs')))]
        ui = [value / 1000 for row in samples for value in row['uiUs']]
        raster = [value / 1000 for row in samples for value in row['rasterUs']]
        first, last = start['monoUs'] * 1000, end['monoUs'] * 1000
        vsync = cadence(ts * 1000 for row in samples for ts in row.get('vsyncUs', [])
                        if first <= ts * 1000 <= last)
        buffers = presented_buffers(gpu, 'surfaceTimesNs', first, last)
        layer = cadence(ts for ts, _ in buffers)
        video = coverage = None
        foreground = layer
        foreground_source = 'Flutter SurfaceFlinger'
        if config.get('surfaceView'):
            video = layer
            native = metadata.get('nativeComposition') or {}
            hcpp = native.get('hcpp') is True
            layered = native.get('layered') is True
            if layered != bool(config.get('layered')):
                raise ValueError(f'Unexpected Flutter surface: {folder} {stage}')
            if config.get('hcpp') and not hcpp:
                raise ValueError(f'HCPP fallback: {folder} {stage}')
            foreground = cadence(ts for ts, _ in presented_buffers(gpu, 'foregroundTimesNs', first, last))
            foreground_source = 'Flutter Overlay SurfaceFlinger' if hcpp else 'Activity SurfaceFlinger'
            if hcpp and (not native.get('attached') or not foreground or not video):
                raise ValueError(f'Missing HCPP presentation evidence: {folder} {stage}')
            if layered:
                if (hcpp or not native.get('attached') or not native.get('foregroundValid')
                        or not video or not foreground):
                    raise ValueError(f'Missing independent layer evidence: {folder} {stage}')
                foreground_source = 'Transparent Flutter SurfaceFlinger'
            elif not hcpp and foreground is None and binary:
                foreground = activity_cadence(folder / f'{stage}.perfetto-trace', binary, first, last)
                foreground_source = 'Activity FrameTimeline'
        elif binary:
            name = (folder / f'{stage}.surface-layer.txt').read_text().strip()
            events_by_kind = texture_events(folder / f'{stage}.perfetto-trace', binary, start['pid'], name)
            video, coverage = texture_cadence(buffers, *events_by_kind)
        elapsed = (end['monoUs'] - start['monoUs']) / 1e6
        drops = [row['frameDrops'] for row in samples if row.get('frameDrops') is not None]
        av = [abs(row['avsyncSeconds']) for row in samples if row.get('avsyncSeconds') is not None]
        output.append({
            'run': folder.name, 'stage': stage, 'backend': config['backend'],
            'requestedRate': config.get('rate', 3),
            'requestedRateAchieved': abs((end['positionMs']-start['positionMs'])/1000/elapsed - config.get('rate', 3)) <= max(.1, config.get('rate', 3)*.05),
            'requestedDirect': config.get('direct', False), 'presentation': metadata.get('presentation', 'Flutter.Texture'),
            'actualOutput': metadata['videoOutput'], 'hwdec': metadata['hwdec'],
            'seconds': elapsed,
            'mediaSecondsPerWallSecond': (end['positionMs']-start['positionMs'])/1000/elapsed,
            'gpuBusyPercent': sum(row['busyUs'] for row in valid_gpu)/sum(row['totalUs'] for row in valid_gpu)*100 if valid_gpu else None,
            'uiP95Ms': percentile(ui, .95), 'rasterP95Ms': percentile(raster, .95),
            'flutterFramesPerSecond': vsync['fps'] if vsync else sum(row['dartFrames'] for row in samples)/elapsed,
            'flutterVsync': vsync, 'videoPresentation': video, 'foregroundPresentation': foreground,
            'foregroundSource': foreground_source if foreground else None,
            'textureMatchFraction': coverage, 'gpuIntervals': len(valid_gpu),
            'decoderDropDelta': end['decoderDrops'] - start['decoderDrops']
                if all(r.get('decoderDrops') is not None for r in (start, end)) else None,
            'nativeFrameDropDelta': drops[-1]-drops[0] if drops else None,
            'nativeAvSyncAbsMaxMs': max(av)*1000 if av else None,
            'cacheBytesMax': max((row['cacheBytes'] for row in samples if row.get('cacheBytes') is not None), default=None),
            'cacheSecondsMax': max((row['cacheSeconds'] for row in samples if row.get('cacheSeconds') is not None), default=None),
            'allControlsVisible': all(row.get('controlsVisible') is True for row in samples),
            'allSubtitlesPresent': all(bool(row.get('subtitle')) for row in samples),
            'minimumVisibleComments': min(row['visible'] for row in samples),
            'maximumVisibleComments': max(row['visible'] for row in samples),
            'danmakuDropDelta': end['danmakuDrops'] - start['danmakuDrops']
                if all(r.get('danmakuDrops') is not None for r in (start, end)) else None,
            'bufferingSamples': sum(row.get('buffering') is True for row in samples),
            'audioAndVideoReady': all(row.get('audioDecoded') and row.get('videoRendered') for row in samples),
            'observedLayerPresentHz': layer['fps'] if layer else None,
            'observedLayerMaxGapMs': layer['maxMs'] if layer else None,
            'cpu': cpu_summary(folder/f'{stage}.perfetto-trace', binary, start, end) if binary else None,
        })
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('runs', type=Path, nargs='+')
    parser.add_argument('--trace-processor', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    rows = [row for folder in args.runs for row in summarize(folder, args.trace_processor)]
    args.output.write_text(json.dumps(rows, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
    for row in rows:
        print(row['stage'], 'GPU', row['gpuBusyPercent'], 'CPU', (row['cpu'] or {}).get('cpuPercentOneCore'),
              'speed', round(row['mediaSecondsPerWallSecond'], 3))


if __name__ == '__main__':
    main()
