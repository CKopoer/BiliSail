import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import prepare_ios_mpv as mpv


@unittest.skipIf(os.name == "nt", "iOS audio output uses POSIX threads and file locks")
class IOSAudioSessionTests(unittest.TestCase):
    def test_concurrent_ownership_and_rollback(self):
        with tempfile.TemporaryDirectory() as tmp:
            binary = Path(tmp) / "session-test"
            subprocess.run([
                "cc", "-std=c11", "-pthread", "-Wall", "-Wextra", "-Werror",
                "-I", mpv.PATCHES, mpv.PATCHES / "ios_audio_session.c",
                mpv.ROOT / "tool/native_tests/ios_audio_session_test.c", "-o", binary,
            ], check=True)
            subprocess.run([binary], check=True, timeout=15)

    def test_staging_matches_flutter_architectures_and_signs_framework(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "cache"
            framework = Path(tmp) / "Mpv.framework"
            framework.mkdir()
            binary = framework / "Mpv"
            binary.write_bytes(b"original")
            framework.with_suffix(".framework.dSYM").mkdir()

            def xcrun(command, check):
                self.assertTrue(check)
                if command[1] == "lipo":
                    self.assertEqual(command[2:-1], ["-create", "sim-arm", "sim-intel", "-output"])
                    command[-1].write_bytes(b"shared")

            with patch.object(mpv, "build_slice", side_effect=lambda _, target, sdk: target), \
                    patch("subprocess.check_output", side_effect=["arm64 x86_64", "sdk"]), \
                    patch("subprocess.run", side_effect=xcrun) as commands, \
                    patch.dict(os.environ, EXPANDED_CODE_SIGN_IDENTITY="test"):
                mpv.stage(framework, "iphonesimulator", cache)
            self.assertEqual(binary.read_bytes(), b"shared")
            self.assertEqual([call.args[0][1] for call in commands.call_args_list],
                             ["lipo", "dsymutil", "strip", "codesign"])
            self.assertEqual(commands.call_args.args[0][-2:], ["test", framework])

    def test_device_build_failure_stops_embedding(self):
        with tempfile.TemporaryDirectory() as tmp:
            framework = Path(tmp) / "Mpv.framework"
            framework.mkdir()
            binary = framework / "Mpv"
            binary.write_bytes(b"original")
            cache = Path(tmp) / "cache"
            with patch("subprocess.check_output", side_effect=["arm64", "sdk"]), \
                    patch.object(mpv, "build_slice", side_effect=RuntimeError("build")) as build:
                with self.assertRaisesRegex(RuntimeError, "build"):
                    mpv.stage(framework, "iphoneos", cache)
                build.assert_called_once_with(cache, "iphone", "sdk")
            self.assertEqual(binary.read_bytes(), b"original")

    def test_slice_cache_rebuilds_invalid_or_outdated_outputs(self):
        def prepare(work, cache):
            recipe = work / "recipe/bilisail"
            recipe.mkdir(parents=True)
            (recipe / "dependencies.json").write_text("[]")

        def compile_slice(command, *, cwd, **kwargs):
            binary = cwd / "slices" / command[-1] / "Mpv"
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b"patched")

        with tempfile.TemporaryDirectory() as tmp, \
                patch("shutil.which", return_value="/usr/bin/tool"), \
                patch.object(mpv, "prepare_sources", side_effect=prepare), \
                patch("subprocess.run", side_effect=compile_slice) as build:
            cache = Path(tmp)
            binary = mpv.build_slice(cache, "iphone", "sdk")
            self.assertEqual(mpv.build_slice(cache, "iphone", "sdk"), binary)
            self.assertEqual(build.call_count, 1)
            binary.write_bytes(b"truncated")
            self.assertEqual(mpv.build_slice(cache, "iphone", "sdk").read_bytes(), b"patched")
            self.assertNotEqual(mpv.build_slice(cache, "iphone", "new-sdk"), binary)
            self.assertEqual(build.call_count, 3)

    def test_source_digest_is_checked_before_extracting(self):
        def download(command, check):
            self.assertEqual(command[0], "curl")
            command[-1].write_bytes(b"invalid archive")

        with tempfile.TemporaryDirectory() as tmp, patch("subprocess.run", side_effect=download):
            work = Path(tmp) / "work"
            work.mkdir()
            with self.assertRaisesRegex(RuntimeError, "Invalid source archive"):
                mpv.prepare_sources(work, Path(tmp))
