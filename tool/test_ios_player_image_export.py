"""Run the real Runner image handler with controlled PhotoKit authorization."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IOSPlayerImageExportTest(unittest.TestCase):
    def test_save_frame(self):
        compiler = os.environ.get("BILISAIL_SWIFTC") or shutil.which("swiftc")
        if not compiler:
            self.skipTest("swiftc unavailable; iOS image export channel not run")
        source = (ROOT / "ios/Runner/DownloadPhotosHandler.swift").read_text(encoding="utf-8")
        start = source.index("final class PlayerImageExportHandler")
        handler = source[start:source.index("\n}", start) + 2]
        fixture = (ROOT / "tool/native_tests/ios_player_image_export_test.swift").read_text(encoding="utf-8")
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(fixture.replace("// PRODUCTION_HANDLER", handler), encoding="utf-8")
            binary = main.with_suffix(".exe" if os.name == "nt" else "")
            subprocess.run([compiler, "-swift-version", "5", str(main), "-o", str(binary)],
                           check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=10)
