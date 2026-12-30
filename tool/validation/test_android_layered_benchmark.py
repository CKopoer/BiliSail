import unittest

from android_layered_benchmark import ACTIVITY, check_soak, hdr_route, metrics, parse_sample, targets


class LayeredPageBenchmarkTest(unittest.TestCase):
    def test_soak_requires_continuous_direct_pq(self):
        row = dict(backend='media_kit / libmpv', layered=True, transfer='pq',
                   audioReady=True, videoReady=True, errors=0, state='playing',
                   quality=125, vo='mediacodec_embed', decoder='mediacodec')
        row.update(phase='soak-0', ms=4000)
        check_soak(row, [])
        check_soak(dict(row, phase='sampled-0', ms=11000), [row])
        for point in [row, dict(row, phase='sampled-0'), dict(row, phase='soak-1', ms=64000)]:
            with self.assertRaises(ValueError):
                check_soak(point, [row])
        for change in [dict(transfer='bt.1886'), dict(quality=80), dict(state='paused'),
                       dict(vo='gpu-next', decoder='mediacodec-copy')]:
            with self.assertRaises(ValueError):
                check_soak(dict(row, **change), [])

    def test_hdr_route_uses_actual_backend_instead_of_requested_case(self):
        row = dict(case='hdr10k-mpv-bench', backend='media_kit / libmpv', layered=True,
                   audioReady=True, videoReady=True, errors=0, vo='gpu-next', decoder='mediacodec-copy')
        self.assertEqual(hdr_route(row), 'gpu')
        self.assertEqual(hdr_route(dict(row, vo='mediacodec_embed', decoder='mediacodec')), 'mpv')
        self.assertEqual(hdr_route(dict(row, backend='Android Media3', video='video/hevc',
                                        decoder='c2.qti.hevc.decoder')), 'media3')
        for invalid in [dict(layered=False), dict(errors=1), dict(videoReady=False),
                        dict(decoder='no'), dict(audioReady=False)]:
            self.assertIsNone(hdr_route(dict(row, **invalid)))

    def test_selects_the_foreground_by_parent_and_never_substitutes_a_window(self):
        tree = f"""RequestedLayerState{{{ACTIVITY}#3 parentId=2}}
RequestedLayerState{{a SurfaceView[{ACTIVITY}]#10 parentId=4 relativeParentId=3 z=1}}
RequestedLayerState{{a SurfaceView[{ACTIVITY}](BLAST)#11 parentId=10}}
RequestedLayerState{{b SurfaceView[{ACTIVITY}]#12 parentId=4 relativeParentId=3 z=-2}}
RequestedLayerState{{b SurfaceView[{ACTIVITY}](BLAST)#13 parentId=12}}
RequestedLayerState{{BiliSail HDR video#14 parentId=12 z=1}}
RequestedLayerState{{[BBQ] BiliSail HDR video#14#15 parentId=14}}"""
        for kind in ['codec', 'HDR']:
            layers = tree.replace('HDR', kind)
            self.assertEqual(targets(layers, True), (
                f'[BBQ] BiliSail {kind} video#14#15', f'a SurfaceView[{ACTIVITY}](BLAST)#11'))
            with self.assertRaises(ValueError):
                targets(layers, False)
            legacy = layers.replace('relativeParentId=3 z=1', 'relativeParentId=3 z=-2')
            self.assertEqual(targets(legacy, False)[1], ACTIVITY + '#3')
            with self.assertRaises(ValueError):
                targets(legacy, True)
            with self.assertRaises(ValueError):
                targets(layers.replace('parentId=10}', 'parentId=99}'), True)

    def test_read_actual_time_and_process_ticks(self):
        raw = ('420.0 1000.0\n42 (the player) R 1 2 3 4 5 6 7 8 9 10 301 50 0\n4 10\n'
               '---\n8333333\n5 66 78\n0 0 0\n---\n8333333\n4 9223372036854775807 0\n3 77 89\n')
        sample = parse_sample(raw.replace('\n', '\r\n'))
        self.assertEqual(sample, dict(time=420., ticks=351, gpu=[4, 10], video=[66], front=[77]))

    def test_repeated_samples_are_not_new_frames_or_new_gpu_intervals(self):
        def history(i, fps):
            last = 1000 + i * fps // 2
            return [int(t * 1e9 / fps) for t in range(last - 126, last + 1)]
        rows = [dict(time=i / 2, ticks=i * 75, gpu=[10 + i // 2, 100],
                     video=history(i, 60), front=history(i, 120)) for i in range(13)]
        data = metrics(rows, 100)
        self.assertEqual(data['appCpu'], 150)
        self.assertEqual(data['deviceGpu'], 13.5)
        self.assertEqual(data['video']['fps'], 60)
        self.assertEqual(data['front']['fps'], 120)
        rows[-1]['front'] = [1, 2]
        with self.assertRaises(ValueError):
            metrics(rows, 100)
