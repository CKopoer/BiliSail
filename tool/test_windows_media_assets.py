"""Check the native bundles and compile input used by the Windows runner."""

import json
from pathlib import Path
import tempfile
import unittest

from media_kit_sources import package_source, stage


class WindowsVideoAssetsTests(unittest.TestCase):
    def test_both_architectures_use_the_reviewed_render_api_build(self):
        catalog = json.loads((package_source("media_kit") / "hook/native_bundles.json").read_text())
        release = (
            "https://github.com/CKopoer/libmpv-win32-video-cmake/releases/download/"
            "windows-ddp-ffmpeg-9.1-2026-12-06"
        )
        digests = {
            "x64": "25d58df76b80e5f3044f892a8709f0f86ce6964b3c353d42ba93564575e0a12f",
            "arm64": "9523f62d16d07cc1ef41c3682d139eb5f0ae145565357c56571443f901121612",
        }
        for arch, digest in digests.items():
            bundle = catalog["bundles"][f"windows_{arch}"]
            self.assertEqual(bundle["url"], f"{release}/mpv-dev-windows-{arch}.zip")
            self.assertEqual(bundle["format"], "zip")
            self.assertEqual(bundle["sha256"], digest)
            self.assertEqual(bundle["library"], "libmpv-2.dll")

    def test_patched_renderer_keeps_upstream_d3d11_and_owns_retired_textures(self):
        with tempfile.TemporaryDirectory() as directory:
            dest = Path(directory) / "plugin"
            source = package_source("media_kit_video")
            stage(source, dest, ["windows"])
            output = (dest / "windows/video_output.cc").read_text(encoding="utf-8")
            self.assertIn("MPV_RENDER_API_TYPE_D3D11", output)
            self.assertIn("std::atomic_load(&output->visible)", output)
            self.assertIn("mpv_render_context_free(render_context_)", output)
            manager = (dest / "windows/video_output_manager.cc").read_text(encoding="utf-8")
            self.assertNotIn(".detach()", manager)
            self.assertIn("management_tasks_.Post", manager)
            # Neighbor initialization must not occupy the foreground worker.
            # Synchronous core reads on either render worker can wait for
            # the very frame that worker is trying to publish.
            header = (dest / "windows/video_output.h").read_text(encoding="utf-8")
            self.assertIn("ThreadPool render_tasks_{1};", header)
            render = output.split("void VideoOutput::NotifyRender()", 1)[1].split(
                "void VideoOutput::Render()", 1)[0]
            self.assertIn("render_tasks_.Post", render)
            self.assertIn("CheckAndResize();", render)
            self.assertIn("Render();", render)
            self.assertIn('mpv_observe_property(handle_, kPause, "pause", MPV_FORMAT_FLAG)', output)
            self.assertNotIn("mpv_get_property(", output)
            self.assertNotIn("GetVideoDimensions(", output)
            mailbox = (dest / "windows/mailbox_swap_chain.cc").read_text(encoding="utf-8")
            self.assertIn("has_completed_frame_", mailbox)
            self.assertIn("context4_->Signal", mailbox)
