"""Offline negative cases for final Android split checks."""

import importlib.util
from io import BytesIO
from pathlib import Path
import struct
import tempfile
import unittest
from zipfile import ZipFile
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("apk", Path(__file__).with_name("verify-android-apk.py"))
apk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(apk)
ARM = apk.TARGETS["android-armv7"]
ARM64 = apk.TARGETS["android-arm64"]


def header(target):
    return (b"\x7fELF" + bytes([target["elfClass"], 1, 1]) + bytes(9)
            + struct.pack("<HH", 3, target["elfMachine"]))


class ApkTest(unittest.TestCase):
    def test_requires_all_three_android_mpv_patch_markers(self):
        markers = (b"current-opensles-performance-mode", b"setPerformanceMode",
                   b"AudioTrack output disconnected, reloading")
        apk.check_mpv_patches(b"\0".join(markers))
        for missing in markers:
            with self.subTest(missing=missing), self.assertRaisesRegex(ValueError, "patch marker"):
                apk.check_mpv_patches(b"\0".join(m for m in markers if m != missing))

    def test_reject_stale_or_incomplete_licenses(self):
        with ZipFile(BytesIO(), "w") as archive:
            for name in ("configure.log", "source.txt"):
                archive.writestr("assets/bili_mux/arm64-v8a/" + name, b"data")
            with self.assertRaises(ValueError):
                apk.check_mux_assets(archive, "arm64-v8a")
            archive.writestr("assets/bili_mux/arm64-v8a/COPYING.LGPLv2.1", b"license")
            apk.check_mux_assets(archive, "arm64-v8a")
            archive.writestr("assets/bili_mux/armeabi-v7a/source.txt", b"stale")
            with self.assertRaises(ValueError):
                apk.check_mux_assets(archive, "arm64-v8a")

    def test_split_requires_exactly_one_copy_of_each_library(self):
        abi = ARM["abi"]
        entries = [f"lib/{abi}/{name}" for name in apk.REQUIRED]
        self.assertEqual(set(apk.check_entries(entries, abi, "release")), apk.REQUIRED)
        for invalid in [entries[1:], entries + entries[:1],
                        entries + ["lib/arm64-v8a/libmpv.so"],
                        entries + ["assets/flutter_assets/kernel_blob.bin"]]:
            with self.assertRaises(ValueError):
                apk.check_entries(invalid, abi, "release")

    def test_debug_validation_layer_matches_the_flutter_engine_for_each_abi(self):
        for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
            with self.subTest(abi=abi):
                libraries = apk.REQUIRED - {"libapp.so"}
                layer = "libVkLayer_khronos_validation.so"
                if abi == "arm64-v8a":
                    libraries.add(layer)
                entries = [f"lib/{abi}/{name}" for name in libraries]
                self.assertEqual(set(apk.check_entries(entries, abi, "debug")), libraries)
                wrong = [f"lib/{abi}/{name}" for name in libraries ^ {layer}]
                with self.assertRaises(ValueError):
                    apk.check_entries(wrong, abi, "debug")
                with self.assertRaises(ValueError):
                    apk.check_entries(entries, abi, "release")

    def test_header_checks_class_and_machine_independently(self):
        for target, wrong in ((ARM, ARM64), (ARM64, ARM)):
            valid = header(target)
            apk.check_header(valid, target)
            for invalid in [valid[:10], header(wrong), header(wrong)[:16] + valid[16:],
                            valid[:16] + header(wrong)[16:]]:
                with self.assertRaises(ValueError):
                    apk.check_header(invalid, target)

    def test_load_alignment_and_runtime_exports(self):
        report = ("  LOAD 0x0000 0x0000 0x0000 0x1000 0x1000 R 0x1000\n"
                  "Symbol table '.dynsym' contains 1 entries:\n")
        with tempfile.TemporaryDirectory() as tmp, patch.object(apk.subprocess, "run"), \
                patch.object(apk, "run", return_value=report):
            path = Path(tmp) / "libbili_mux.so"
            path.write_bytes(header(ARM64))
            with self.assertRaisesRegex(ValueError, "alignment"):
                apk.inspect_library("readelf", path, ARM64)
            path.write_bytes(header(ARM))
            with self.assertRaisesRegex(ValueError, "required exports"):
                apk.inspect_library("readelf", path, ARM)

    def test_versions_and_optional_imports(self):
        imports, exports = apk.symbols("""
Symbol table '.dynsym' contains 4 entries:
  1: 00000000 0 FUNC GLOBAL DEFAULT UND abort@LIBC
  2: 00000000 0 FUNC WEAK DEFAULT UND optional
  3: 00001000 8 FUNC GLOBAL DEFAULT 12 abort@@LIBC
  4: 00001008 8 FUNC GLOBAL DEFAULT 12 old@LIBC
""")
        self.assertEqual(imports, {"abort@LIBC"})
        self.assertEqual(exports, {"abort", "abort@LIBC", "old@LIBC"})

    def test_only_declared_dependency_closure_may_resolve_strong_imports(self):
        libs = {
            "app": apk.Library({"plugin"}, {"fn", "abort@LIBC", "vkNew"}, set()),
            "plugin": apk.Library({"libc.so", "missing.so"}, set(), {"fn"}),
            "other": apk.Library(set(), set(), {"vkNew"}),
        }
        system = {"libc.so": {"abort@LIBC"}, "libvulkan.so": {"vkNew"}}
        self.assertEqual(apk.unresolved(libs, system), {
            "app": ["missing.so", "vkNew"], "plugin": ["missing.so"],
        })
        libs["plugin"].needed = {"libc.so", "libvulkan.so"}
        self.assertFalse(apk.unresolved(libs, system))
