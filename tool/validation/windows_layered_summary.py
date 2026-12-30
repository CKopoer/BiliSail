"""Summarize only equivalent, strictly admitted local Windows probe runs."""

from collections import defaultdict
from datetime import datetime
import json
from math import ceil
from pathlib import Path
from statistics import mean
import sys


ROOT = Path(__file__).resolve().parents[2] / 'build' / 'validation'


def read(name):
    return json.loads((ROOT / name).read_text(encoding='utf-8-sig'))


def rows(name):
    values = (ROOT / name).read_text(encoding='utf-8-sig').splitlines()
    return [json.loads(line) for line in values]


def at(row):
    return datetime.fromisoformat(row['timeUtc'].replace('Z', '+00:00')).timestamp()


def summarize(label, mode):
    name = f'{label}-{mode}'
    path = f'windows-gpu-playback-{name}'
    fixture = read(path + '.fixture.json')
    run = rows(path + '.jsonl')
    pixels = read(f'windows-layered-{name}.colors.json')
    if (set(pixels) != {'first', 'video-warmup', 'detached', 'inline'}
            or not all(p['passed'] and len(p['colors']) == 6 for p in pixels.values())):
        raise ValueError(f'{name}: missing or mismatched chart')
    first = run[0]
    layered = mode != 'compatible'
    if any(r['mode'] != mode or r['generation'] != first['generation']
           or r['hwdec'] != 'd3d11va' or not r['audioDecoded']
           or ('textureCreated' in r and r['textureCreated'] == layered)
           or r['videoSync'] != 'audio'
           or r['layeredSurface'] != layered or len(r['planes']) != int(layered)
           or r['videoOutput'] != ('gpu-next' if layered else 'libmpv')
           or (layered and (r['targetTransfer'] != 'srgb' or not r['planes'][0]['sdr']))
           for r in run):
        raise ValueError(f'{name}: unexpected output or source')
    if [r['views'] for r in run if r['stage'] in ('first', 'detached', 'inline')] != [1, 2, 1]:
        raise ValueError(f'{name}: missing window handoff')
    counters = rows(f'windows-gpu-engine-{name}.jsonl')
    result = {'mode': mode, 'firstFrameMs': first['readyMs']}
    if 'textureCreated' in first:
        result['textureCreated'] = first['textureCreated']
    if mode == 'layeredGpu':
        result['handoffSubmissions'] = [
            r['planes'][0]['submitted'] for r in run
            if r['stage'] in ('seek', 'detached', 'inline')
        ]
    for stage in ['video', 'danmaku']:
        start, = [r for r in run if r['stage'] == stage + '-warmup']
        sample = [r for r in run if r['stage'] == stage]
        if len(sample) != fixture['seconds'] or any(
                r['buffering'] or r['phase'] != 'playing'
                or r['directVideo'] != (mode == 'layered')
                or (mode != 'compatible' and (len(r['planes']) != 1 or not r['planes'][0]['shown']))
                or (stage == 'danmaku' and not r['visible']) for r in sample):
            raise ValueError(f'{name}: incomplete or fallback samples in {stage}')
        end = sample[-1]
        elapsed = at(end) - at(start)
        gpu = defaultdict(lambda: defaultdict(float))
        cpu = {}
        cycles = {}
        for row in counters:
            t = at(row)
            if row['pid'] == first['pid'] and at(start) + 1 <= t <= at(end):
                gpu[t][row['engineType']] += row['percent']
                cpu[t] = row['cpuSeconds']
                if row.get('cpuCycles') is not None:
                    cycles[t] = row['cpuCycles']
        if len(cpu) < 5:
            raise ValueError(f'{name}: not enough in-stage GPU samples')
        raster = sorted(us for row in sample for us in row['rasterUs'])
        stats = {
            'counters': len(cpu),
            'cpuOneCorePct': round((cpu[max(cpu)] - cpu[min(cpu)]) * 100 / (max(cpu) - min(cpu)), 2),
            'gpuPct': {engine: round(mean(t[engine] for t in gpu.values()), 3)
                       for engine in ('3d', 'videodecode', 'videoprocessing', 'copy')
                       if all(engine in t for t in gpu.values())},
            'rasterP95ms': raster[ceil(.95 * len(raster)) - 1] / 1000 if raster else None,
            'flutterFrames': len(raster),
            'visible': round(mean(r['visible'] for r in sample), 1),
            'frameDrops': end['frameDrops'] - start['frameDrops'],
            'decoderDrops': end['decoderDrops'] - start['decoderDrops'],
            'progress': round((end['positionMs'] - start['positionMs']) / 1000 / elapsed, 3),
            'output': [end['outputWidth'], end['outputHeight']],
        }
        if cycles.keys() == cpu.keys():
            stats['millionCyclesPerSecond'] = round(
                (cycles[max(cpu)] - cycles[min(cpu)]) / (max(cpu) - min(cpu)) / 1e6, 1)
        if layered:
            for key in ['submitted', 'blits']:
                delta = end['planes'][0][key] - start['planes'][0][key]
                stats[key + 'PerSecond'] = round(delta / elapsed, 2)
            stats['input'] = end['planes'][0]['input']
            if (stats['submittedPerSecond'] < 1
                    or (mode == 'layeredGpu' and stats['blitsPerSecond'] != 0)
                    or (mode == 'layered' and (
                        stats['input'] not in ('nv12', 'p010')
                        or abs(stats['blitsPerSecond'] - stats['submittedPerSecond']) > .2))):
                raise ValueError(f'{name}: missing layer progress or mixed output')
        result[stage] = stats
    key = (fixture['mediaSha256'], fixture['mpvSha256'], fixture['seconds'],
           first['decodedWidth'], first['decodedHeight'], first['dpr'])
    return key, result


if __name__ == '__main__':
    runs = [summarize(sys.argv[1], mode) for mode in
            (sys.argv[2:] or ['compatible', 'layeredGpu', 'layered'])]
    if len({k for k, _ in runs}) != 1:
        raise ValueError('Different fixtures or measurement conditions')
    print(json.dumps([result for _, result in runs], indent=2))
