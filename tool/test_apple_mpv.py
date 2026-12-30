"""Offline regression for the Darwin framework used by the sample-buffer VO."""

import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import prepare_ios_mpv as mpv


@unittest.skipIf(os.name == "nt", "Darwin staging requires fcntl and symlinks")
class AppleMpvTests(unittest.TestCase):
    def test_macos_preserves_flutter_framework_layout_and_universal_architectures(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            framework = root / "native_assets/Mpv.framework"
            version = framework / "Versions/A"
            version.mkdir(parents=True)
            (framework / "Versions/Current").symlink_to("A")
            (framework / "Mpv").symlink_to("Versions/Current/Mpv")
            (version / "Mpv").write_bytes(b"template")

            def xcrun(command, check):
                self.assertTrue(check)
                if command[1] == "lipo":
                    self.assertEqual(command[2:-1], ["-create", "mac-arm", "mac-intel", "-output"])
                    command[-1].write_bytes(b"universal")

            with patch.object(mpv, "build_slice", side_effect=lambda _, target, sdk: target), \
                    patch("subprocess.check_output", side_effect=["arm64 x86_64", "sdk"]), \
                    patch("subprocess.run", side_effect=xcrun) as run:
                mpv.stage(framework, "macosx", root / "cache")
            self.assertTrue((framework / "Mpv").is_symlink())
            self.assertEqual((version / "Mpv").read_bytes(), b"universal")
            self.assertEqual(run.call_args.args[0][1], "codesign")
            self.assertEqual(run.call_args.args[0][-1], framework)

    def test_executable_link_must_stay_in_build_local_framework(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            framework = root / "Mpv.framework"
            framework.mkdir()
            library = root / "shared"
            library.write_bytes(b"untouched")
            (framework / "Mpv").symlink_to(library)
            with self.assertRaises(ValueError):
                mpv.stage(framework, "macosx", root / "cache")
            self.assertEqual(library.read_bytes(), b"untouched")

    def test_vo_changes_invalidate_cache_for_both_platforms(self):
        def prepare(work, cache):
            recipe = work / "recipe/bilisail"
            recipe.mkdir(parents=True)
            (recipe / "dependencies.json").write_text("[]")

        def compile_slice(command, *, cwd, **kwargs):
            binary = cwd / "slices" / command[-1] / "Mpv"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"updated")

        with tempfile.TemporaryDirectory() as tmp, \
                patch("shutil.which", return_value="/tool"), \
                patch.object(mpv, "prepare_sources", side_effect=prepare), \
                patch("subprocess.run", side_effect=compile_slice) as build:
            root = Path(tmp)
            source = root / "mpv"
            source.mkdir()
            with patch.object(mpv, "SHARED", source):
                def slices():
                    return [mpv.build_slice(root, target, "sdk") for target in ("mac-arm", "iphone")]

                vo = source / "vo_apple_samplebuffer.m"
                vo.write_text("first")
                previous = slices()
                self.assertEqual(previous, slices())
                vo.write_text("next")
                for before, after in zip(previous, slices()):
                    self.assertNotEqual(before, after)
            self.assertEqual(build.call_count, 4)
