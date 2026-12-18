"""Exercise the runner's file operations on a local temporary volume."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IOSDownloadFilesTest(unittest.TestCase):
    def test_download_files(self):
        compiler = os.environ.get("BILISAIL_SWIFTC") or shutil.which("swiftc")
        if not compiler:
            self.skipTest("swiftc unavailable")
        sources = [ROOT / "ios/Runner" / name for name in (
            "DownloadFiles.swift", "DownloadStorageHandler.swift", "DownloadPhotosHandler.swift"
        )]
        subprocess.run([compiler, "-swift-version", "5", "-parse", *sources],
                       check=True, timeout=60)
        fixture = ROOT / "tool/native_tests/ios_download_files_test.swift"
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(sources[0].read_text(encoding="utf-8") + "\n" +
                            fixture.read_text(encoding="utf-8"), encoding="utf-8")
            binary = main.with_suffix(".exe" if os.name == "nt" else "")
            subprocess.run([compiler, "-swift-version", "5", str(main), "-o", str(binary)],
                           check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=15)
