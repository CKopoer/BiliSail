import json
from pathlib import Path
import tempfile
import unittest

from android_surface_layers import hcpp_foreground, layered_surfaces
from summarize_android_surface import cadence, presented_buffers, summarize, texture_cadence


class SurfaceCadenceTest(unittest.TestCase):
    def test_underlay_uses_flutter_identity_and_video_parent_not_the_newest_surface(self):
        layers = """RequestedLayerState{abc SurfaceView[dev.bilisail.bilisail.test/Main](BLAST)#11 parentId=10}
RequestedLayerState{def SurfaceView[dev.bilisail.bilisail.test/Main]#12 parentId=7}
RequestedLayerState{def SurfaceView[dev.bilisail.bilisail.test/Main](BLAST)#13 parentId=12}
RequestedLayerState{BiliSail codec video#14 parentId=12 z=1}
RequestedLayerState{[BBQ] BiliSail codec video#14#15 parentId=14}
RequestedLayerState{[BBQ] BiliSail codec video#20#21 parentId=20}"""
        ids = {'foreground': 'abc', 'underlay': 'def'}
        self.assertEqual(layered_surfaces(layers, ids), (
            '[BBQ] BiliSail codec video#14#15', 'abc SurfaceView[dev.bilisail.bilisail.test/Main](BLAST)#11'))
        self.assertEqual(layered_surfaces(layers.replace('parentId=12 z', 'parentId=7 z'), ids), (None, None))
        self.assertEqual(layered_surfaces(layers, dict(ids, foreground='def')), (None, None))

    def test_hcpp_uses_the_application_overlay_child_not_the_flutter_background(self):
        layers = """RequestedLayerState{Bounds for - dev.bilisail.bilisail.test/MainActivity#10 parentId=8}
RequestedLayerState{Flutter Overlay Surface#11 parentId=10 z=1000}
RequestedLayerState{[BBQ] Flutter Overlay Surface#11#12 parentId=11}
RequestedLayerState{ImpellerSurface#13 parentId=12}
RequestedLayerState{ImpellerSurface#14 parentId=9}
RequestedLayerState{Flutter Overlay Surface#20 parentId=19}
RequestedLayerState{ImpellerSurface#21 parentId=20}"""
        self.assertEqual(hcpp_foreground(layers), 'ImpellerSurface#13')
        self.assertIsNone(hcpp_foreground(layers.replace('parentId=12', 'parentId=0')))
        self.assertIsNone(hcpp_foreground(layers + '\nImpellerSurface#22 parentId=11'))

    def test_completed_probe_must_not_silently_exclude_a_failed_case(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / 'events.jsonl').write_text('{"type":"case-failed","stage":"hc"}\n{"type":"complete"}\n')
            with self.assertRaisesRegex(ValueError, 'hc'):
                summarize(path, None)

    def test_hcpp_rejects_fallback_and_absent_overlay_instead_of_counting_activity(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / 'a.gpu.jsonl').write_text('{"surfaceTimesNs":[[1,1000,1],[2,2000,2]]}\n')
            for enabled, reason in [(False, 'HCPP fallback'), (True, 'Missing HCPP')]:
                events = [
                    dict(type='stage-config', scenario=dict(surfaceView=True, hcpp=True)),
                    dict(type='metadata', nativeComposition=dict(hcpp=enabled, attached=True)),
                    dict(type='phase-start', monoUs=1, uiUs=[], rasterUs=[]),
                    dict(type='phase-end', monoUs=2, uiUs=[], rasterUs=[]),
                    dict(type='complete'),
                ]
                (path / 'events.jsonl').write_text('\n'.join(json.dumps(dict(stage='a', **e)) for e in events))
                with self.assertRaisesRegex(ValueError, reason):
                    summarize(path, None)

    def test_layered_requires_both_presentations_and_a_valid_transparent_surface(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            times = [[1, 1000, 1], [2, 2000, 2]]
            for active, valid, front, back in [
                (False, True, times, times), (True, False, times, times),
                (True, True, [], times), (True, True, times, []),
            ]:
                (path / 'a.gpu.jsonl').write_text(json.dumps(
                    dict(surfaceTimesNs=back, foregroundTimesNs=front)))
                events = [
                    dict(type='stage-config', scenario=dict(surfaceView=True, layered=True)),
                    dict(type='metadata', nativeComposition=dict(
                        attached=True, hcpp=False, layered=active, foregroundValid=valid)),
                    dict(type='phase-start', monoUs=1, uiUs=[], rasterUs=[]),
                    dict(type='phase-end', monoUs=2, uiUs=[], rasterUs=[]),
                    dict(type='complete'),
                ]
                (path / 'events.jsonl').write_text('\n'.join(json.dumps(dict(stage='a', **e)) for e in events))
                reason = 'Missing independent layer evidence' if active else 'Unexpected Flutter surface'
                with self.assertRaisesRegex(ValueError, reason):
                    summarize(path, None)

    def test_latency_ignores_pending_repeated_and_out_of_window_frames(self):
        rows = [{'surfaceTimesNs': [[10, 100, 9], [11, 120, 10], [12, 2**63-1, 11]]},
                {'surfaceTimesNs': [[11, 120, 10], [12, 140, 11], [13, 160, 12]]}]
        self.assertEqual(presented_buffers(rows, 'surfaceTimesNs', 110, 150),
                         [(120, 11), (140, 12)])

    def test_long_intervals_count_gaps_between_distinct_presents(self):
        result = cadence([0, 8_250_000, 8_250_000, 24_750_000])
        self.assertEqual(result['over12_5msPercent'], 50)
        self.assertEqual(result['p99Ms'], 16.5)

    def test_dropped_ui_frame_does_not_lose_a_video_visible_on_the_next_frame(self):
        acquired = [10, 20, 30, 40, 50, 60]
        buffers = [(ts + 5, ts) for ts in acquired if ts != 30]
        video, coverage = texture_cadence(buffers, acquired, [9, 29, 49])
        self.assertEqual(coverage, 1)
        self.assertEqual(video['frames'], 3)
        self.assertEqual(cadence(ts for ts, _ in buffers)['frames'], 5)

    def test_missing_and_unmatched_buffers_do_not_become_video_fps(self):
        self.assertIsNone(cadence([]))
        self.assertIsNone(texture_cadence([(100, 20)], [], [19])[0])
        video, coverage = texture_cadence([(100, 10), (3000000, 2000000)], [9], [8])
        self.assertIsNone(video)
        self.assertEqual(coverage, .5)


if __name__ == '__main__':
    unittest.main()
