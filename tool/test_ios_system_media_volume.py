"""Run the iOS system volume channel against a delayed MediaPlayer slider."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IOSSystemMediaVolumeTest(unittest.TestCase):
    def test_first_swipe_and_unavailable_route(self):
        compiler = os.environ.get("BILISAIL_SWIFTC") or shutil.which("swiftc")
        if not compiler:
            self.skipTest("swiftc unavailable; iOS volume channel not run")
        delegate = (ROOT / "ios/Runner/AppDelegate.swift").read_text(encoding="utf-8")
        start = delegate.index("private final class SystemMediaVolumeHandler")
        handler = delegate[start:delegate.index("\n}", start) + 2]
        fixture = (ROOT / "tool/native_tests/ios_system_media_volume_test.swift").read_text(encoding="utf-8")
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "main.swift"
            source.write_text(fixture.replace("// PRODUCTION_HANDLER", handler), encoding="utf-8")
            binary = source.with_suffix(".exe" if os.name == "nt" else "")
            subprocess.run([compiler, "-swift-version", "5", str(source), "-o", str(binary)],
                           check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=10)
